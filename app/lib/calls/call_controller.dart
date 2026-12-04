import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_controller.dart' show friendlyError;

import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/openim_service.dart';
import '../im/social_service.dart';
import '../live/live_cohost.dart';
import 'media_policy.dart';
import 'call_signal.dart';

enum CallPhase {
  idle,
  preparing,
  calling,
  ringing,
  connecting,
  connected,
  reconnecting,
  failed,
  ending,
}

class CallMediaEvent {
  const CallMediaEvent(
    this.type, {
    this.userId = '',
    this.available = false,
    this.message = '',
    this.code,
  });
  final String type, userId, message;
  final bool available;
  final int? code;
}

abstract interface class CallMedia {
  Stream<CallMediaEvent> get events;
  Future<void> connect(Json credentials, {required bool video});
  Future<void> disconnect();
  void clearViews();
  void bindLocal(int viewId);
  void bindRemote(String userId, int viewId);
  void mute(bool value);
  void speaker(bool value);
  void camera(bool value);
  void switchCamera();
}

abstract interface class ScreenShareMedia {
  Future<void> startScreenShare();
  Future<void> stopScreenShare();
}

/// Backend status is authoritative. SDK/media callbacks never accept a call,
/// grant access, manufacture credentials or change the backend's provider policy.
class CallController extends ChangeNotifier {
  CallController({
    required this.api,
    required this.im,
    required this.media,
    required this.requestPermissions,
    this.isMediaBusy,
    this.presentUi = true,
  }) {
    _events = media.events.listen(_onMedia);
    _signals = im.messages.stream.listen((message) {
      unawaited(handleSignal(message.toJson()).catchError((Object _) {}));
    });
    _business = im.businessMessages.stream.listen((value) {
      unawaited(handleSignal(value).catchError((Object _) {}));
    });
  }
  final BusinessApi api;
  final OpenImService im;
  final CallMedia media;
  final Future<void> Function(bool video) requestPermissions;
  final bool Function()? isMediaBusy;
  final bool presentUi;
  late final StreamSubscription<CallMediaEvent> _events;
  late final StreamSubscription<dynamic> _signals, _business;
  CallPhase phase = CallPhase.idle;
  String room = '',
      peerId = '',
      peerName = '',
      peerAvatar = '',
      error = '',
      remoteId = '';
  bool video = false,
      incoming = false,
      muted = false,
      speaker = true,
      camera = false;
  bool remoteVideo = false, minimized = false;
  bool held = false, audioInterrupted = false, endingFailed = false;
  bool get effectiveMuted => muted || held || audioInterrupted;
  bool _lastReject = false;
  final _busyRooms = <String>{};
  int seconds = 0;
  String mediaProvider = 'tencent';
  int mediaEpoch = 1;
  bool _fallingBack = false;
  int _generation = 0, _idleConfirmations = 0;
  int? _timeoutInFlight;
  int? _sessionGeneration;
  String _sessionUser = '';
  bool _polling = false,
      _changing = false,
      _mediaReady = false,
      _accepted = false,
      _disposed = false;
  Timer? _pollTimer, _timeout, _duration;
  DateTime? _connectedAt;
  DateTime? _answeredAt;

  /// Lock-screen answer time. The in-app clock starts when media connects,
  /// which is later than the system call the person already accepted.
  void noteAnswered(DateTime time) {
    final now = DateTime.now();
    if (time.isBefore(now.subtract(const Duration(minutes: 3)))) return;
    if (time.isAfter(now.add(const Duration(seconds: 5)))) return;
    final mark = time.isAfter(now) ? now : time;
    _answeredAt = mark;
    if (_connectedAt == null || mark.isBefore(_connectedAt!)) {
      _connectedAt = mark;
      if (phase == CallPhase.connected || phase == CallPhase.reconnecting) {
        seconds = now.difference(mark).inSeconds;
        _notify();
      }
    }
  }
  bool get active => phase != CallPhase.idle;
  bool _matchesSession(int? generation, String owner) =>
      owner.isNotEmpty &&
      generation == api.vault.generation &&
      api.vault.session?.userId == owner &&
      api.vault.session?.token.isNotEmpty == true;
  bool get _sameSession => _matchesSession(_sessionGeneration, _sessionUser);
  bool _currentCall(int generation) =>
      !_disposed && generation == _generation && _sameSession;
  Future<void> _finishOperation(int generation) async {
    if (_disposed || generation != _generation) return;
    _changing = false;
    // Session cleanup can be waiting on another native service while the
    // permission sheet resolves. Never let that continuation use a new login.
    if (!_sameSession) await reset();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void startMonitoring() {
    if (!presentUi || _disposed || isMediaBusy?.call() == true) return;
    _pollTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(synchronize().catchError((Object _) {})),
    );
    unawaited(synchronize().catchError((Object _) {}));
  }

  void stopMonitoring() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> handleSignal(dynamic raw) async {
    if (!presentUi || _disposed || !im.ready) return;
    final sessionGeneration = api.vault.generation;
    final owner = api.vault.session?.userId ?? '';
    if (!_matchesSession(sessionGeneration, owner) || im.userId != owner) {
      return;
    }
    final signal = parseCallSignal(raw);
    if (signal == null) return;
    final signalRoom = '${signal['roomName']}';
    if (signal['action'] == 1 &&
        (isMediaBusy?.call() == true || (active && room != signalRoom))) {
      // The existing signal endpoint ends only the invitation being declined.
      // Never use the current room for a busy reply to a different invitation.
      if (!_busyRooms.add(signalRoom)) return;
      if (_busyRooms.length > 128) _busyRooms.remove(_busyRooms.first);
      try {
        final state = objectMap(await api.get('/front/api/call/status'));
        if (_disposed ||
            !_matchesSession(sessionGeneration, owner) ||
            state['roomName'] != signalRoom ||
            state['status'] != 'ringing') {
          return;
        }
        await api.post('/front/api/call/signal', {
          'action': 'busy',
          'roomName': signalRoom,
        });
      } catch (_) {
        _busyRooms.remove(signalRoom);
      }
      return;
    }
    if (active && room.isNotEmpty && room != signalRoom) return;
    // Even duplicate, delayed or terminal messages must pass server status.
    // A forged/old accepted event cannot open the microphone or a token route.
    await synchronize();
  }

  Future<void> start({
    required String userId,
    required String name,
    String avatar = '',
    required bool withVideo,
  }) async {
    if (_disposed) throw const ApiError('通话页面已关闭');
    if (isMediaBusy?.call() == true) throw const ApiError('请先离开当前会议');
    if (active || _changing) throw const ApiError('当前已有通话，请先结束');
    if (!im.ready) throw const ApiError('消息服务还未连接');
    final sessionGeneration = api.vault.generation;
    final owner = api.vault.session?.userId ?? '';
    if (!_matchesSession(sessionGeneration, owner) || im.userId != owner) {
      throw const ApiError('登录状态已改变，请重新连接');
    }
    _changing = true;
    final generation = ++_generation;
    _sessionGeneration = sessionGeneration;
    _sessionUser = owner;
    phase = CallPhase.preparing;
    peerId = userId;
    peerName = name;
    peerAvatar = avatar;
    video = withVideo;
    camera = withVideo;
    incoming = false;
    error = '';
    endingFailed = false;
    _notify();
    try {
      unawaited(yieldLiveCohostRoom?.call() ?? Future<void>.value());
      await requestPermissions(video);
      if (!_currentCall(generation)) return;
      final response = objectMap(
        await api.post('/front/api/call/initiate', {
          'userID': userId,
          'callType': video ? 'c100' : 'c101',
          'maxParticipants': 2,
        }),
      );
      final createdRoom = '${response['roomName'] ?? ''}';
      if (!_currentCall(generation)) {
        // A cancel while initiate was in flight must not strand a ringing room.
        if (createdRoom.isNotEmpty &&
            _matchesSession(sessionGeneration, owner)) {
          await api.post('/front/api/call/end', {'roomName': createdRoom});
        }
        return;
      }
      if (createdRoom.isEmpty) throw const ApiError('呼叫响应缺少房间信息');
      room = createdRoom;
      phase = CallPhase.calling;
      _notify();
      _startTimeout();
      await _connect(response, generation);
    } catch (e) {
      if (_currentCall(generation)) {
        error = friendlyError(e);
        phase = CallPhase.failed;
        _notify();
      }
    } finally {
      await _finishOperation(generation);
    }
  }

  Future<void> accept() async {
    if (_disposed) return;
    if (active && !_sameSession) {
      await reset();
      return;
    }
    if (phase != CallPhase.ringing || _changing || room.isEmpty) return;
    final generation = _generation, expectedRoom = room;
    _changing = true;
    phase = CallPhase.connecting;
    error = '';
    _notify();
    try {
      unawaited(yieldLiveCohostRoom?.call() ?? Future<void>.value());
      await requestPermissions(video);
      if (!_currentCall(generation) || room != expectedRoom) return;
      final response = objectMap(
        await api.post('/front/api/call/respond', {
          'roomName': room,
          'action': 'accept',
        }),
      );
      if (!_currentCall(generation)) return;
      _accepted = true;
      _timeout?.cancel();
      await _connect(response, generation);
    } catch (e) {
      if (_currentCall(generation)) {
        error = friendlyError(e);
        phase = CallPhase.failed;
        _notify();
      }
    } finally {
      await _finishOperation(generation);
    }
  }

  Future<void> synchronize() async {
    if (_disposed) return;
    if (active && !_sameSession) {
      await reset();
      return;
    }
    if (isMediaBusy?.call() == true) return;
    if (_polling ||
        !im.ready ||
        _changing ||
        _fallingBack ||
        phase == CallPhase.ending) {
      return;
    }
    _polling = true;
    final generation = _generation, expectedRoom = room;
    final sessionGeneration = api.vault.generation;
    final owner = api.vault.session?.userId ?? '';
    try {
      if (!_matchesSession(sessionGeneration, owner) || im.userId != owner) {
        return;
      }
      final state = objectMap(await api.get('/front/api/call/status'));
      if (_disposed ||
          !_matchesSession(sessionGeneration, owner) ||
          generation != _generation ||
          room != expectedRoom ||
          isMediaBusy?.call() == true) {
        return;
      }
      final currentRoom = '${state['roomName'] ?? ''}';
      if (active) {
        if (state['status'] == 'idle' && room.isNotEmpty) {
          if (++_idleConfirmations >= 2) await reset();
          return;
        }
        _idleConfirmations = 0;
        if (currentRoom != room) return;
        if (video && state['callType'] == 'c101') {
          video = false;
          camera = false;
          remoteVideo = false;
          media.camera(false);
          _notify();
        }
        if (!incoming && !_accepted && state['status'] == 'in_call') {
          _accepted = true;
          _timeout?.cancel();
          if (_mediaReady) {
            _connected();
          } else {
            await retry();
          }
        }
        // A whole-call provider migration is never inferred from network errors.
        if (state['mediaProvider'] == 'cn2' &&
            state['cn2FallbackApproved'] == true &&
            intValue(state['mediaEpoch']) > mediaEpoch &&
            state['status'] == 'in_call' &&
            !_fallingBack) {
          await retry();
        }
        return;
      }
      if (state['status'] != 'ringing' ||
          currentRoom.isEmpty ||
          '${state['peerID'] ?? ''}'.isEmpty) {
        return;
      }
      ++_generation;
      _sessionGeneration = sessionGeneration;
      _sessionUser = owner;
      room = currentRoom;
      peerId = '${state['peerID']}';
      peerName = '来电';
      peerAvatar = '';
      video = state['callType'] == 'c100';
      camera = video;
      incoming = true;
      phase = CallPhase.ringing;
      error = '';
      _notify();
      unawaited(yieldLiveCohostRoom?.call() ?? Future<void>.value());
      _startTimeout();
      final incomingGeneration = _generation;
      try {
        final users = await im.sdk.userManager.getUsersInfo(
          userIDList: [peerId],
        );
        if (!_currentCall(incomingGeneration) || users.isEmpty) return;
        peerName = users.first.nickname ?? '来电';
        peerAvatar = users.first.faceURL ?? '';
        _notify();
      } catch (_) {
        /* Incoming controls remain usable if profile lookup fails. */
      }
    } catch (_) {
      // A timeout/502 is not evidence that the call ended. Keep current media.
    } finally {
      _polling = false;
    }
  }

  Future<void> _connect(Json credentials, int generation) async {
    if (!_currentCall(generation)) return;
    final provider = '${credentials['mediaProvider'] ?? 'tencent'}';
    if (provider == 'cn2' &&
        !approvedCn2(
          credentials,
          minimumEpoch: mediaEpoch > 1 ? mediaEpoch : 2,
        )) {
      throw const ApiError('后台没有批准应急媒体线路');
    }
    if (mediaProvider == 'cn2' && provider != 'cn2') {
      throw const ApiError('媒体版本已过期，请重新连接');
    }
    // Server migration is authoritative even if connecting the new SDK fails.
    // A subsequent retry must not resurrect stale primary credentials.
    mediaProvider = provider;
    mediaEpoch = intValue(credentials['mediaEpoch']);
    if (mediaEpoch < 1) mediaEpoch = 1;
    _mediaReady = false;
    try {
      await media.connect(credentials, video: video);
    } catch (e) {
      if (_currentCall(generation) &&
          provider == 'tencent' &&
          regionUnavailable(e)) {
        await _fallback(e, generation);
        return;
      }
      rethrow;
    }
    // Each media adapter owns cancellation of its native join. A late old
    // completion must not disconnect the replacement call on this same adapter.
    if (!_currentCall(generation)) return;
    _mediaReady = true;
    media.mute(effectiveMuted);
    media.speaker(speaker);
    media.camera(camera);
    if (_accepted) _connected();
  }

  Future<void> _fallback(Object reason, int generation) async {
    if (_fallingBack ||
        mediaProvider != 'tencent' ||
        room.isEmpty ||
        !_currentCall(generation)) {
      return;
    }
    _fallingBack = true;
    try {
      final credentials = objectMap(
        await api.post('/front/api/call/fallback', {
          'roomName': room,
          'failedProvider': 'tencent',
          'reasonCode': 'tencent-region-unavailable',
          'reason': '$reason',
        }),
      );
      if (!_currentCall(generation)) return;
      if (!approvedCn2(credentials, minimumEpoch: mediaEpoch + 1)) {
        throw const ApiError('后台未允许切换应急媒体线路');
      }
      await _connect(credentials, generation);
    } finally {
      if (generation == _generation) _fallingBack = false;
      if (!_disposed && generation == _generation && !_sameSession) {
        await reset();
      }
    }
  }

  Future<void> _runtimeFallback(CallMediaEvent event) async {
    final generation = _generation;
    try {
      await _fallback(ApiError(event.message, code: event.code), generation);
    } catch (e) {
      if (_currentCall(generation)) {
        error = friendlyError(e);
        phase = CallPhase.failed;
        _notify();
      }
    }
  }

  void _connected() {
    phase = CallPhase.connected;
    error = '';
    _connectedAt ??= _answeredAt ?? DateTime.now();
    seconds = DateTime.now().difference(_connectedAt!).inSeconds;
    if (seconds < 0) seconds = 0;
    _duration ??= Timer.periodic(const Duration(seconds: 1), (_) {
      seconds = DateTime.now().difference(_connectedAt!).inSeconds;
      _notify();
    });
    _notify();
  }

  Future<void> retry() async {
    if (_disposed) return;
    if (active && !_sameSession) {
      await reset();
      return;
    }
    if (_changing || _fallingBack || room.isEmpty) return;
    if (endingFailed) {
      await end(reject: _lastReject);
      return;
    }
    _changing = true;
    final generation = _generation;
    phase = CallPhase.connecting;
    error = '';
    _notify();
    try {
      // Do not turn an unanswered invitation into an accepted call via getToken.
      final status = objectMap(await api.get('/front/api/call/status'));
      if (!_currentCall(generation)) return;
      if (status['roomName'] != room || status['status'] != 'in_call') {
        throw const ApiError('通话尚未接通或已结束，请挂断后重拨');
      }
      unawaited(yieldLiveCohostRoom?.call() ?? Future<void>.value());
      await requestPermissions(video);
      if (!_currentCall(generation)) return;
      final credentials = objectMap(
        await api.post('/front/api/call/getToken', {'roomName': room}),
      );
      if (!_currentCall(generation)) return;
      _accepted = true;
      await _connect(credentials, generation);
    } catch (e) {
      if (_currentCall(generation)) {
        error = friendlyError(e);
        phase = CallPhase.failed;
        _notify();
      }
    } finally {
      await _finishOperation(generation);
    }
  }

  void _startTimeout() {
    _timeout?.cancel();
    final generation = _generation, expectedRoom = room;
    _timeout = Timer(const Duration(seconds: 60), () {
      unawaited(_confirmNoReply(generation, expectedRoom));
    });
  }

  Future<void> _confirmNoReply(int generation, String expectedRoom) async {
    if (!_currentCall(generation) ||
        room != expectedRoom ||
        _accepted ||
        _timeoutInFlight == generation) {
      return;
    }
    _timeoutInFlight = generation;
    Json state = const {};
    try {
      try {
        // Unlike end, the server's atomic no_reply transition cannot terminate
        // an invitation that the other participant has just accepted.
        state = objectMap(
          await api.post('/front/api/call/signal', {
            'action': 'no_reply',
            'roomName': expectedRoom,
          }),
        );
      } catch (_) {
        if (!_currentCall(generation) || room != expectedRoom) return;
        try {
          state = objectMap(await api.get('/front/api/call/status'));
        } catch (_) {
          // Unknown transport outcome permits local cleanup, never a follow-up
          // destructive end that could hang up an already accepted peer.
        }
      }
      if (!_currentCall(generation) || room != expectedRoom) return;
      if (_accepted ||
          (state['status'] == 'in_call' && state['roomName'] == expectedRoom)) {
        _accepted = true;
        _timeout?.cancel();
        if (_mediaReady) _connected();
        return;
      }
      await reset();
    } catch (e) {
      if (_currentCall(generation)) {
        error = friendlyError(e);
        phase = CallPhase.failed;
        _notify();
      }
    } finally {
      if (_timeoutInFlight == generation) _timeoutInFlight = null;
    }
  }

  void _onMedia(CallMediaEvent event) {
    if (_disposed || !_sameSession || !active || phase == CallPhase.ending) {
      return;
    }
    switch (event.type) {
      case 'video':
        remoteId = event.userId;
        remoteVideo = event.available;
      case 'reconnecting':
        if (_accepted) phase = CallPhase.reconnecting;
      case 'reconnected':
        if (_accepted && _mediaReady) _connected();
      case 'error':
        if (localAudioDeviceError(event.code)) return;
        if (!_changing &&
            !_fallingBack &&
            mediaProvider == 'tencent' &&
            regionUnavailable(ApiError(event.message, code: event.code))) {
          unawaited(_runtimeFallback(event));
          return;
        }
        error = friendlyError(ApiError(event.message, code: event.code));
        phase = CallPhase.failed;
      case 'remote-left':
        if (event.userId == remoteId) remoteVideo = false;
    }
    _notify();
  }

  Future<void> end({bool reject = false}) async {
    if (_disposed) return;
    if (active && !_sameSession) {
      await reset();
      return;
    }
    if (!active || phase == CallPhase.ending) return;
    final expectedRoom = room;
    final generation = ++_generation;
    _lastReject = reject;
    _changing = false;
    _timeout?.cancel();
    _timeoutInFlight = null;
    phase = CallPhase.ending;
    _notify();
    var localMediaStopped = false;
    try {
      await media.disconnect();
      localMediaStopped = true;
      if (generation != _generation) return;
      if (!_sameSession) {
        await reset();
        return;
      }
      if (expectedRoom.isNotEmpty) {
        await api.post(
          reject ? '/front/api/call/respond' : '/front/api/call/end',
          {'roomName': expectedRoom, if (reject) 'action': 'reject'},
        );
      }
      if (generation == _generation) await reset();
    } catch (e) {
      if (generation != _generation) return;
      if (!_sameSession) {
        await reset();
        return;
      }
      if (localMediaStopped) {
        // Capture is already stopped. A missed server confirm is not a call
        // the user still has to hang up.
        try {
          await reset();
        } catch (_) {}
        return;
      }
      // A native failure is not proof that capture has stopped.
      error = '本机音视频结束未完成，请重试：${friendlyError(e)}';
      endingFailed = true;
      phase = CallPhase.failed;
      _notify();
    }
  }

  Future<void> reset() async {
    final generation = ++_generation;
    phase = CallPhase.ending;
    _changing = false;
    _timeout?.cancel();
    _timeoutInFlight = null;
    _duration?.cancel();
    _duration = null;
    Object? cleanupFailure;
    StackTrace? cleanupStack;
    try {
      await media.disconnect();
    } catch (error, stack) {
      cleanupFailure = error;
      cleanupStack = stack;
    }
    if (generation != _generation) return;
    // The adapter keeps ownership of any still-draining native resources.
    // A cleanup failure must not retain the old account's call/UI state.
    media.clearViews();
    room = '';
    peerId = '';
    remoteId = '';
    error = '';
    seconds = 0;
    _connectedAt = null;
    _answeredAt = null;
    phase = CallPhase.idle;
    minimized = false;
    _accepted = false;
    _mediaReady = false;
    mediaProvider = 'tencent';
    mediaEpoch = 1;
    _fallingBack = false;
    muted = false;
    held = false;
    audioInterrupted = false;
    endingFailed = false;
    speaker = true;
    remoteVideo = false;
    camera = false;
    _idleConfirmations = 0;
    _sessionGeneration = null;
    _sessionUser = '';
    _notify();
    if (cleanupFailure != null) {
      Error.throwWithStackTrace(cleanupFailure, cleanupStack!);
    }
  }

  void toggleMuted() {
    setMuted(!muted);
  }

  void setMuted(bool value) {
    if (muted == value) return;
    muted = value;
    if (_mediaReady) media.mute(effectiveMuted);
    _notify();
  }

  void setHeld(bool value) {
    if (held == value) return;
    held = value;
    if (_mediaReady) media.mute(effectiveMuted);
    _notify();
  }

  void setAudioInterrupted(bool value) {
    if (audioInterrupted == value) return;
    audioInterrupted = value;
    if (_mediaReady) media.mute(effectiveMuted);
    _notify();
  }

  void toggleSpeaker() {
    speaker = !speaker;
    media.speaker(speaker);
    _notify();
  }

  /// The iOS system call screen changed the route. Do not set it again.
  void adoptSpeaker(bool value) {
    if (speaker == value) return;
    speaker = value;
    _notify();
  }

  void toggleCamera() {
    camera = !camera;
    media.camera(camera);
    _notify();
  }

  void minimize(bool value) {
    minimized = value;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    stopMonitoring();
    _timeout?.cancel();
    _duration?.cancel();
    unawaited(_events.cancel());
    unawaited(_signals.cancel());
    unawaited(_business.cancel());
    unawaited(media.disconnect().catchError((Object _) {}));
    super.dispose();
  }
}
