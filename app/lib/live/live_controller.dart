import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_controller.dart' show friendlyError;
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../core/system_realtime.dart';
import '../im/social_service.dart';

/// Authentication query strings rotate while a stream stays the same. A
/// status refresh must not destroy the player every time a signed URL changes.
String playbackIdentity(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'webrtc' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(value)) {
    return '';
  }
  return uri.replace(query: '', fragment: '').toString();
}

/// The meeting audience must stay on low-latency playback. Never silently
/// substitute HLS/FLV or rewrite a signed URL supplied by the backend.
List<String> livePlaybackCandidates(Json snapshot) {
  final url = '${snapshot['playback_url'] ?? ''}'.trim();
  return playbackIdentity(url).isEmpty ? const [] : [url];
}

abstract interface class LivePlayback {
  Future<void> open(String url);
  Future<void> pause();
  Future<void> resume();
  Future<void> close();
}

/// Rotated auth may be retained for the next connection without interrupting
/// a healthy current stream. Implementations must not connect from this call.
abstract interface class LivePlaybackSourceUpdates {
  void updateSource(String url);
}

class LiveController extends ChangeNotifier {
  LiveController({
    required this.api,
    required this.streamId,
    required this.playback,
    this.realtime,
    this.recoveryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
  }) : _sessionGeneration = api.vault.generation,
       _sessionUser = api.vault.session?.userId ?? '';
  final BusinessApi api;
  final String streamId;
  final LivePlayback playback;
  final SystemRealtimeClient? realtime;
  final List<Duration> recoveryDelays;
  final int _sessionGeneration;
  final String _sessionUser;
  SystemRealtimeSubscription? _subscription;
  final _attempted = <String>{};
  Json snapshot = {};
  final messages = <int, Json>{};
  String error = '', chatError = '', playbackError = '', _source = '';
  bool busy = false,
      sending = false,
      _disposed = false,
      _chatBusy = false,
      _opening = false,
      _foreground = true,
      _visible = true,
      _interrupted = false,
      _wantsPlayback = true,
      _holdPlayback = false,
      _playbackReady = false,
      _sourceNeedsRefresh = false,
      _syncingPlayback = false,
      _syncPlaybackAgain = false,
      _started = false,
      _refreshPending = false,
      _retryPlaybackPending = false,
      _recoveryEligible = false,
      _recoveryQueued = false,
      _recoveringNow = false,
      _chatRefreshPending = false;
  int _generation = 0,
      _chatCursor = 0,
      _playbackFailureEpoch = 0,
      _sourceEpoch = 0;
  int _recoveryEpoch = 0, _recoveryAttempts = 0;
  String _recoveryIdentity = '';
  int _healthyStatusTicks = 0, _healthyChatTicks = 0;
  Timer? _statusTimer, _chatTimer, _recoveryTimer, _screenRepull;
  bool _screenPresenterKnown = false;
  String _screenPresenter = '';
  bool get live => snapshot['status'] == 'live';
  bool get wantsPlayback => _wantsPlayback;
  bool get holdingPlayback => _holdPlayback;
  bool get _sameSession =>
      _sessionUser.isNotEmpty &&
      api.vault.generation == _sessionGeneration &&
      api.vault.session?.userId == _sessionUser &&
      api.vault.session?.token.isNotEmpty == true;
  bool get sessionValid => _sameSession;
  bool get playbackAllowed =>
      !_disposed && _sameSession && _foreground && _visible && !_interrupted;
  bool get _mayRecover =>
      playbackAllowed && live && _wantsPlayback && _recoveryEligible;
  bool get reconnecting =>
      _mayRecover &&
      (_recoveryTimer != null || _recoveryQueued || _recoveringNow);
  bool get _shouldPlay =>
      playbackAllowed &&
      live &&
      _wantsPlayback &&
      !_holdPlayback &&
      _playbackReady &&
      !_sourceNeedsRefresh &&
      playbackError.isEmpty;
  List<Json> get chat =>
      messages.values.toList()
        ..sort((a, b) => intValue(a['id']).compareTo(intValue(b['id'])));
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void start() {
    if (_disposed || _started) return;
    _started = true;
    _statusTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_foreground || !_visible) return;
      if (_realtimeHealthy && ++_healthyStatusTicks < 3) return;
      _healthyStatusTicks = 0;
      unawaited(refresh());
    });
    _chatTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_foreground || !_visible || !live) return;
      if (_realtimeHealthy && ++_healthyChatTicks < 10) return;
      _healthyChatTicks = 0;
      unawaited(refreshChat());
    });
    unawaited(refresh());
    unawaited(_subscribeRealtime());
  }

  // Push is the fast path. Keep a 30-second HTTP safety refresh while subscribed,
  // and restore the original short polling as soon as the channel is unhealthy.
  // A connected socket alone is not evidence that this room is authorized.
  bool get _realtimeHealthy =>
      realtime?.connected == true && _subscription?.active == true;

  Future<void> _subscribeRealtime() async {
    final client = realtime;
    if (client == null) return;
    try {
      final subscription = await client.subscribeLive(
        streamId,
        onEvent: _realtimeEvent,
        onResync: _requestResync,
      );
      if (_disposed || !_sameSession) {
        subscription.dispose();
      } else {
        _subscription = subscription;
      }
    } catch (_) {
      // A failed/unsupported realtime connection never blocks HTTP watching.
    }
  }

  void _realtimeEvent(Json event) {
    if (_disposed || !_sameSession || event['channel'] != 'live:$streamId') {
      return;
    }
    if (event['type'] == 'live.interaction.changed') {
      final action = '${objectMap(event['payload'])['action'] ?? ''}';
      // Only a screen-share layout change needs a new fast-live pull.
      // Joining or leaving a microphone does not.
      if (action == 'screen_start' || action == 'screen_stop') {
        _reopenForScreen(action);
      }
      return;
    }
    if (event['type'] == 'live.chat.message') {
      final message = objectMap(event['payload'])['message'];
      if (message is Map<String, dynamic>) {
        _append(message);
        _notify();
      }
      return;
    }
    if (const {
      'live.started',
      'live.ready',
      'live.stopped',
      'live.host.expired',
      'live.permission_revoked',
    }.contains(event['type'])) {
      if (const {
        'live.stopped',
        'live.host.expired',
        'live.permission_revoked',
      }.contains(event['type'])) {
        _requireFreshSource();
        unawaited(_syncPlayback());
      }
      _requestResync();
    }
  }

  void _requestResync() {
    if (_disposed) return;
    _refreshPending = _chatRefreshPending = true;
    _drainRealtimeRefresh();
  }

  void _drainRealtimeRefresh() {
    if (_disposed || !_sameSession || !_foreground || !_visible) return;
    if (_recoveryQueued && !busy) unawaited(_runRecovery(_recoveryEpoch));
    if (_refreshPending && !busy) unawaited(refresh());
    if (_chatRefreshPending && !_chatBusy) unawaited(refreshChat());
  }

  Future<void> refresh({bool retryPlayback = false}) {
    if (retryPlayback) _cancelRecovery(resetBudget: true);
    return _refresh(retryPlayback: retryPlayback);
  }

  Future<void> _refresh({
    bool retryPlayback = false,
    int? automaticRecoveryEpoch,
  }) async {
    if (_disposed) return;
    if (!_sameSession) {
      _cancelRecovery();
      await _syncPlayback();
      _notify();
      return;
    }
    if (busy) {
      if (retryPlayback || _sourceNeedsRefresh) {
        _retryPlaybackPending = _retryPlaybackPending || retryPlayback;
        _refreshPending = true;
      }
      return;
    }
    retryPlayback = retryPlayback || _retryPlaybackPending;
    _retryPlaybackPending = false;
    _refreshPending = false;
    busy = true;
    _notify();
    final generation = _generation;
    final sourceEpoch = _sourceEpoch;
    try {
      final value = objectMap(
        await api.get('/front/api/live/status', {'stream_id': streamId}),
      );
      if (_disposed || generation != _generation) return;
      if (!_sameSession) {
        _cancelRecovery();
        await _syncPlayback();
        return;
      }
      if (automaticRecoveryEpoch != null &&
          automaticRecoveryEpoch != _recoveryEpoch) {
        return;
      }
      snapshot = value;
      error = '';
      if (value.containsKey('screen_presenter_id')) {
        final presenter = '${value['screen_presenter_id'] ?? ''}';
        if (_screenPresenterKnown && presenter != _screenPresenter) {
          retryPlayback = true;
        }
        _screenPresenter = presenter;
        _screenPresenterKnown = true;
      }
      final identity = playbackIdentity(
        '${value['playback_url'] ?? ''}'.trim(),
      );
      if (!live) {
        _cancelRecovery();
      } else if (identity.isNotEmpty) {
        if (_recoveryIdentity.isNotEmpty && identity != _recoveryIdentity) {
          _cancelRecovery(resetBudget: true);
        }
        _recoveryIdentity = identity;
      }
      if (sourceEpoch == _sourceEpoch && playbackAllowed && _wantsPlayback) {
        _sourceNeedsRefresh = false;
      } else if (sourceEpoch != _sourceEpoch &&
          playbackAllowed &&
          _wantsPlayback) {
        // A response requested before we were paused cannot authorize a fresh
        // connection after returning. Ask for a current signed URL instead.
        _refreshPending = true;
      }
      await _reconcilePlayback(retryPlayback: retryPlayback);
      if (live) unawaited(refreshChat());
    } catch (e) {
      if (!_disposed && generation == _generation) {
        if (!_sameSession) {
          _cancelRecovery();
          await _syncPlayback();
          return;
        }
        if (automaticRecoveryEpoch != null &&
            automaticRecoveryEpoch != _recoveryEpoch) {
          return;
        }
        error = friendlyError(e);
        if ((_recoveryEligible || automaticRecoveryEpoch != null) &&
            !_retryableStatusFailure(e)) {
          _cancelRecovery();
        }
        if (e is ApiError &&
            (e.unauthorized || e.statusCode == 403 || e.code == 403)) {
          _cancelRecovery();
          playbackError = error;
          await _syncPlayback();
        }
      }
    } finally {
      busy = false;
      _notify();
      _drainRealtimeRefresh();
    }
  }

  void failedPlayback(String reason, {bool recoverable = false}) {
    if (_disposed || !live) return;
    ++_playbackFailureEpoch;
    // Classification is supplied by the transport, never inferred from a
    // translated message. Unknown/auth/config errors require explicit retry.
    _cancelRecovery();
    _recoveryEligible = recoverable && playbackAllowed && _wantsPlayback;
    playbackError = _playbackFailureMessage(ApiError(reason));
    unawaited(_syncPlayback());
    _scheduleRecovery();
    _notify();
  }

  static bool _retryableStatusFailure(Object failure) {
    if (failure is! ApiError || failure.unauthorized) return false;
    final status = failure.statusCode;
    return failure.retryable ||
        status == 408 ||
        status == 429 ||
        (status != null && status >= 500 && status < 600);
  }

  void _cancelRecovery({bool resetBudget = false}) {
    ++_recoveryEpoch;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _recoveryQueued = false;
    _recoveryEligible = false;
    if (resetBudget) _recoveryAttempts = 0;
  }

  void _scheduleRecovery() {
    if (!_mayRecover ||
        _recoveryTimer != null ||
        _recoveryQueued ||
        _recoveryAttempts >= 3 ||
        _recoveryAttempts >= recoveryDelays.length) {
      return;
    }
    final epoch = _recoveryEpoch;
    _recoveryTimer = Timer(recoveryDelays[_recoveryAttempts], () {
      _recoveryTimer = null;
      if (!_mayRecover || epoch != _recoveryEpoch) {
        _cancelRecovery();
        unawaited(_syncPlayback());
        _notify();
        return;
      }
      unawaited(_runRecovery(epoch));
    });
  }

  Future<void> _runRecovery(int epoch) async {
    if (!_mayRecover || epoch != _recoveryEpoch) return;
    if (busy) {
      _recoveryQueued = true;
      return;
    }
    _recoveryQueued = false;
    ++_recoveryAttempts;
    _recoveringNow = true;
    _notify();
    try {
      // Every reconnect obtains current backend authorization. Neither a
      // cached signed URL nor the success of open()/resume() resets the budget.
      await _refresh(retryPlayback: true, automaticRecoveryEpoch: epoch);
    } finally {
      _recoveringNow = false;
      if (_mayRecover && playbackError.isNotEmpty) _scheduleRecovery();
      _notify();
    }
  }

  static String _playbackFailureMessage(Object failure) {
    if (failure is ApiError &&
        !RegExp(
          r'://|txSecret|txTime|usersig|\n',
          caseSensitive: false,
        ).hasMatch(failure.message)) {
      return friendlyError(failure);
    }
    return '快直播连接暂时中断，请点击重试';
  }

  Future<void> setHoldPlayback(bool value) async {
    if (_disposed || _holdPlayback == value) return;
    _holdPlayback = value;
    await _syncPlayback();
    _notify();
  }

  Future<void> _reconcilePlayback({bool retryPlayback = false}) async {
    if (_disposed) return;
    if (retryPlayback && !_holdPlayback) _attempted.clear();
    if (_holdPlayback) {
      await _syncPlayback();
      return;
    }
    if (!live || !playbackAllowed || !_wantsPlayback || _sourceNeedsRefresh) {
      await _syncPlayback();
      return;
    }
    final urls = livePlaybackCandidates(snapshot);
    if (urls.isEmpty) {
      _cancelRecovery();
      playbackError = '此直播暂未提供快直播地址，请稍后重试';
      await _syncPlayback();
      return;
    }
    final sourceUpdates = playback;
    if (sourceUpdates is LivePlaybackSourceUpdates &&
        playbackIdentity(urls.single) == _source) {
      (sourceUpdates as LivePlaybackSourceUpdates).updateSource(urls.single);
    }
    final healthy =
        _playbackReady &&
        playbackError.isEmpty &&
        urls.any((url) => playbackIdentity(url) == _source);
    if (retryPlayback || !healthy) {
      await _openNext(urls);
    } else {
      await _syncPlayback();
    }
  }

  Future<void> _openNext(List<String> urls) async {
    if (_opening ||
        _holdPlayback ||
        !playbackAllowed ||
        !_wantsPlayback ||
        !live) {
      return;
    }
    _opening = true;
    final generation = _generation;
    try {
      for (final url in urls) {
        if (_holdPlayback || !playbackAllowed || !_wantsPlayback || !live)
          return;
        final identity = playbackIdentity(url);
        // Keep failure suppression scoped to the current source. A later
        // A -> B -> A stream change is not a retry loop for the old source.
        _attempted.removeWhere((attempt) => attempt != identity);
        if (!_attempted.add(identity)) continue;
        final failureEpoch = _playbackFailureEpoch;
        _playbackReady = false;
        playbackError = '';
        try {
          await playback.open(url);
          if (_disposed || generation != _generation) {
            await playback.close();
            return;
          }
          _source = identity;
          _playbackReady = true;
          // Some native SDKs report failure via a callback before open()
          // completes. Do not turn that failure back into a healthy player.
          if (failureEpoch == _playbackFailureEpoch) playbackError = '';
          await _syncPlayback();
          return;
        } catch (e) {
          if (_disposed || generation != _generation) return;
          _cancelRecovery();
          playbackError = _playbackFailureMessage(e);
          await _syncPlayback();
        }
      }
    } finally {
      _opening = false;
      _notify();
    }
  }

  Future<void> refreshChat() async {
    if (_chatBusy || _disposed || !_sameSession) return;
    _chatRefreshPending = false;
    _chatBusy = true;
    try {
      final result = await api.get('/front/api/live/chat', {
        'stream_id': streamId,
        // Only HTTP acknowledgements advance the catch-up cursor. A newer
        // websocket message or own send must not skip an earlier missed row.
        'after_id': _chatCursor,
        'limit': 100,
      });
      if (_disposed || !_sameSession) return;
      final rows = result is List ? result : objectMap(result)['messages'];
      if (rows is List) {
        for (final value in rows.whereType<Map>()) {
          final message = Map<String, dynamic>.from(value);
          _append(message);
          final id = intValue(message['id']);
          if (id > _chatCursor) _chatCursor = id;
        }
      }
      chatError = '';
    } catch (_) {
      if (!_disposed) chatError = '互动暂时未同步，观看不受影响';
    } finally {
      _chatBusy = false;
      _notify();
      _drainRealtimeRefresh();
    }
  }

  void _append(Json value) {
    final id = intValue(value['id']);
    if (id > 0) messages[id] = value;
    if (messages.length > 500) {
      final keys = messages.keys.toList()..sort();
      for (final key in keys.take(messages.length - 500)) {
        messages.remove(key);
      }
    }
  }

  Future<bool> send(String content) async {
    if (!live ||
        sending ||
        content.trim().isEmpty ||
        _disposed ||
        !_sameSession) {
      return false;
    }
    if (content.trim().runes.length > 500) throw const ApiError('最多发送 500 字');
    sending = true;
    _notify();
    try {
      final message = objectMap(
        await api.post('/front/api/live/chat/send', {
          'stream_id': streamId,
          'content': content.trim(),
        }),
      );
      if (!_disposed && _sameSession) _append(message);
      return true;
    } finally {
      sending = false;
      _notify();
    }
  }

  Future<void> setPlaybackRequested(bool value) async {
    if (_disposed || (value && (!playbackAllowed || !live))) return;
    if (_wantsPlayback == value) return;
    _wantsPlayback = value;
    if (value) {
      await refresh(retryPlayback: playbackError.isNotEmpty);
    } else {
      _requireFreshSource();
      await _syncPlayback();
    }
    _notify();
  }

  /// Serialize native commands so a delayed play completion cannot win over a
  /// newer pause from a call, covered route or background transition.
  Future<void> _syncPlayback() async {
    if (_disposed) return;
    if (_syncingPlayback) {
      _syncPlaybackAgain = true;
      return;
    }
    _syncingPlayback = true;
    try {
      do {
        _syncPlaybackAgain = false;
        final shouldPlay = _shouldPlay;
        try {
          if (shouldPlay) {
            await playback.resume();
          } else {
            await playback.pause();
          }
        } catch (_) {
          if (!_disposed) {
            _cancelRecovery();
            playbackError = '快直播连接暂时中断，请点击重试';
            // A native resume may start audio before it reports failure.
            // Reconcile once to pause; a failed pause must not spin forever.
            if (shouldPlay) _syncPlaybackAgain = true;
            _notify();
          }
        }
      } while (_syncPlaybackAgain && !_disposed);
    } finally {
      _syncingPlayback = false;
    }
  }

  Future<void> foreground(bool value) async {
    if (_disposed || _foreground == value) return;
    _foreground = value;
    await _availabilityChanged(value);
    _drainRealtimeRefresh();
    _notify();
  }

  Future<void> visible(bool value) async {
    if (_disposed || _visible == value) return;
    _visible = value;
    await _availabilityChanged(value);
    _drainRealtimeRefresh();
    _notify();
  }

  Future<void> interrupted(bool value) async {
    if (_disposed || _interrupted == value) return;
    _interrupted = value;
    await _availabilityChanged(!value);
    _notify();
  }

  /// The CDN mix changes resolution when the host shares a screen. An open
  /// fast-live session keeps the previous picture, so pull the same URL again.
  void _reopenForScreen(String action) {
    if (_disposed || !live) return;
    unawaited(refresh(retryPlayback: true));
    _screenRepull?.cancel();
    if (action != 'screen_start') return;
    _screenRepull = Timer(const Duration(seconds: 2), () {
      if (!_disposed && live) unawaited(refresh(retryPlayback: true));
    });
  }

  void _requireFreshSource() {
    _cancelRecovery();
    _retryPlaybackPending = false;
    _sourceNeedsRefresh = true;
    ++_sourceEpoch;
  }

  Future<void> _availabilityChanged(bool available) async {
    if (!available) _requireFreshSource();
    if (playbackAllowed && _wantsPlayback) {
      // pause() stops WebRTC rather than buffering the live stream. Never
      // restart with an old signed URL after a long background interruption.
      await refresh();
    } else {
      await _syncPlayback();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelRecovery();
    ++_generation;
    _statusTimer?.cancel();
    _chatTimer?.cancel();
    _screenRepull?.cancel();
    _subscription?.dispose();
    _subscription = null;
    unawaited(playback.close().catchError((Object _) {}));
    super.dispose();
  }
}
