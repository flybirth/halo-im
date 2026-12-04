import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_controller.dart' show friendlyError;
import '../calls/call_controller.dart';
import '../calls/media_policy.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';

class MeetingController extends ChangeNotifier {
  MeetingController({
    required this.api,
    required this.userId,
    required Json initial,
    required this.media,
  }) : snapshot = {...initial},
       _sessionGeneration = api.vault.generation,
       credentials = objectMap(initial['tencent_credentials'] ?? initial),
       screenCredentials =
           initial['tencent_screen_credentials'] is Map
               ? Map<String, dynamic>.from(
                   initial['tencent_screen_credentials'] as Map,
                 )
               : <String, dynamic>{},
       id = '${initial['meeting_id'] ?? initial['id'] ?? ''}',
       code = '${initial['meeting_code'] ?? ''}' {
    _events = media.events.listen((event) {
      if (_disposed || ended || !_sameSession) return;
      if (event.type == 'screen-stopped' && sharing) unawaited(stopSharing());
      if (event.type == 'video') {
        if (event.available) {
          videos.add(event.userId);
        } else {
          videos.remove(event.userId);
        }
      }
      if (event.type == 'screen') {
        if (event.available) {
          screens.add(event.userId);
        } else {
          screens.remove(event.userId);
        }
      }
      if (event.type == 'audio' && !event.userId.startsWith('screen_')) {
        if (event.available) {
          mics.add(event.userId);
        } else {
          mics.remove(event.userId);
        }
      }
      if (event.type == 'remote-left') {
        videos.remove(event.userId);
        screens.remove(event.userId);
        mics.remove(event.userId);
      }
      if (event.type == 'error' && !localAudioDeviceError(event.code)) {
        error = friendlyError(ApiError(event.message, code: event.code));
        connected = false;
      }
      if (event.type == 'reconnecting') error = '网络中断，正在重连…';
      if (event.type == 'reconnected') {
        error = '';
        connected = true;
      }
      _notify();
    });
    _muteEvent = intValue(initial['mute_all_event']);
  }
  final BusinessApi api;
  final String userId, id, code;
  final CallMedia media;
  final Json credentials, screenCredentials;
  final int _sessionGeneration;
  Json snapshot;
  List<Json> participants = [];
  final discussion = <int, Json>{},
      videos = <String>{},
      screens = <String>{},
      mics = <String>{};
  bool micOpen(String memberId) =>
      memberId == userId ? !muted : mics.contains(memberId);
  late StreamSubscription<CallMediaEvent> _events;
  Timer? _poll;
  String error = '', discussionError = '';
  bool connected = false,
      camera = false,
      // A meeting must not publish the microphone until the user opens it.
      muted = true,
      speaker = true,
      ended = false,
      changing = false;
  bool _disposed = false, _refreshing = false;
  bool _membershipReleased = false;
  Future<void>? _leaving;
  Future<void>? _closing;
  int _muteEvent = 0;
  int _discussionCursor = 0;
  bool sharing = false, screenChanging = false;
  bool _screenReserved = false;
  int _screenGeneration = 0;
  bool get _sameSession =>
      api.vault.generation == _sessionGeneration &&
      userId.isNotEmpty &&
      api.vault.session?.userId == userId &&
      api.vault.session?.token.isNotEmpty == true;
  bool get host =>
      snapshot['creator_id'] == userId && snapshot['role'] == 'host';
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> connect({required bool video}) async {
    if (changing || ended || _disposed || !_sameSession) return;
    changing = true;
    error = '';
    _notify();
    try {
      if (!['tencent', 'livekit'].contains(snapshot['media_provider'])) {
        throw const ApiError('该会议没有可用的后台媒体凭据');
      }
      await media.connect({
        ...credentials,
        if (screenCredentials.isNotEmpty)
          'tencent_screen_credentials': screenCredentials,
        // Meetings must reopen a mic that a crash left closed. Calls do not
        // set this: a second startLocalAudio on a CallKit call publishes silence.
        'linkx_meeting_mic': true,
      }, video: video);
      if (_disposed || ended || !_sameSession) {
        await media.disconnect();
        return;
      }
      connected = true;
      camera = video;
      media.mute(muted);
      media.speaker(speaker);
      _poll ??= Timer.periodic(const Duration(seconds: 4), (_) => refresh());
      await refresh();
    } catch (e) {
      if (!_disposed) error = friendlyError(e);
    } finally {
      changing = false;
      _notify();
    }
  }

  Future<void> refresh() async {
    if (_refreshing || _disposed || ended) return;
    if (!_sameSession) {
      await finish('登录会话已改变，请重新加入会议');
      return;
    }
    _refreshing = true;
    try {
      final fresh = objectMap(
        await api.get('/front/api/meeting/status', {'meeting_code': code}),
      );
      if (_disposed || ended || !_sameSession) return;
      snapshot = {...snapshot, ...fresh};
      final screen = fresh['screen_share'];
      if ((sharing || _screenReserved) &&
          screen is Map &&
          (screen['active'] != true || screen['user_id'] != userId)) {
        ++_screenGeneration;
        sharing = false;
        _screenReserved = false;
        if (media is ScreenShareMedia) {
          await (media as ScreenShareMedia).stopScreenShare();
        }
      }
      if (_disposed || ended || !_sameSession) return;
      if (['ended', 'expired', 'cancelled'].contains(fresh['status'])) {
        await finish('会议已结束');
        return;
      }
      final roster = objectMap(
        await api.get('/front/api/meeting/participants', {'meeting_id': id}),
      );
      if (_disposed || ended || !_sameSession) return;
      if (roster['removed'] == true) {
        await finish('你已被主持人移出会议');
        return;
      }
      participants = (roster['participants'] as List? ?? [])
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList();
      final event = intValue(fresh['mute_all_event']);
      if (event > _muteEvent && !host) {
        muted = true;
        media.mute(true);
      }
      _muteEvent = event;
      error = '';
      try {
        final value = objectMap(
          await api.get('/front/api/meeting/discussion', {
            'meeting_id': id,
            // A local send ACK can arrive ahead of another member's message.
            // Only HTTP catch-up advances the read cursor, as in live chat.
            'after_id': _discussionCursor,
            'limit': 100,
          }),
        );
        if (_disposed || ended || !_sameSession) return;
        final rows = (value['messages'] as List? ?? []).whereType<Map>();
        _mergeDiscussion(rows);
        for (final row in rows) {
          final id = intValue(row['id']);
          if (id > _discussionCursor) _discussionCursor = id;
        }
        discussionError = '';
      } catch (_) {
        discussionError = '讨论暂未同步，请稍后重试';
      }
    } on ApiError catch (e) {
      if (e.code == 404) {
        await finish('会议已结束或已离开');
      } else {
        error = friendlyError(e);
      }
    } catch (e) {
      error = friendlyError(e);
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  Future<void> send(String text) async {
    if (ended || _disposed || !_sameSession || text.trim().isEmpty) return;
    if (text.runes.length > 500) throw const ApiError('最多发送 500 字');
    final row = objectMap(
      await api.post('/front/api/meeting/discussion/send', {
        'meeting_id': id,
        'content': text.trim(),
      }),
    );
    if (!_disposed && !ended && _sameSession) {
      _mergeDiscussion([row]);
      _notify();
    }
  }

  void _mergeDiscussion(Iterable<Map> rows) {
    for (final row in rows) {
      final id = intValue(row['id']);
      if (id > 0) discussion[id] = Map<String, dynamic>.from(row);
    }
    // Keep the highest cursor even when older rows are evicted. Poll overlap
    // and send acknowledgements replace the same ID instead of duplicating it.
    if (discussion.length > 500) {
      final ids = discussion.keys.toList()..sort();
      for (final id in ids.take(ids.length - 500)) {
        discussion.remove(id);
      }
    }
  }

  Future<void> startSharing() async {
    if (ended ||
        _disposed ||
        !_sameSession ||
        !connected ||
        screenChanging ||
        sharing) {
      return;
    }
    if (media is! ScreenShareMedia) throw const ApiError('当前媒体线路不支持投屏');
    screenChanging = true;
    final generation = ++_screenGeneration;
    _notify();
    try {
      final config = objectMap(await api.get('/front/api/meeting/config'));
      final rights = objectMap(config['permissions']);
      if (!enabledValue(rights['can_share_screen'])) {
        throw const ApiError('当前账号没有投屏权限');
      }
      if (ended ||
          _disposed ||
          !_sameSession ||
          generation != _screenGeneration) {
        return;
      }
      final state = objectMap(
        await api.post('/front/api/meeting/screen-share/start', {
          'meeting_id': id,
        }),
      );
      if (state['active'] != true || state['user_id'] != userId) {
        throw const ApiError('已有其他成员投屏，请等待其结束');
      }
      _screenReserved = true;
      if (ended ||
          _disposed ||
          !_sameSession ||
          generation != _screenGeneration) {
        throw const ApiError('会议状态已改变');
      }
      await (media as ScreenShareMedia).startScreenShare();
      if (ended ||
          _disposed ||
          !_sameSession ||
          generation != _screenGeneration) {
        throw const ApiError('投屏已取消');
      }
      // The host may revoke the reservation while Android's system chooser
      // is open. A late permission result never revives that reservation.
      final fresh = objectMap(
        await api.get('/front/api/meeting/status', {'meeting_code': code}),
      );
      final ownership = objectMap(fresh['screen_share']);
      if (ownership['active'] != true || ownership['user_id'] != userId) {
        _screenReserved = false;
        throw const ApiError('投屏权限已被主持人收回，请重新申请');
      }
      if (ended ||
          _disposed ||
          !_sameSession ||
          generation != _screenGeneration) {
        throw const ApiError('投屏已取消');
      }
      sharing = true;
      snapshot['screen_share'] = state;
    } catch (_) {
      await (media as ScreenShareMedia).stopScreenShare();
      if (_screenReserved && _sameSession) {
        _screenReserved = false;
        try {
          await api.post('/front/api/meeting/screen-share/stop', {
            'meeting_id': id,
          });
        } catch (_) {}
      }
      rethrow;
    } finally {
      screenChanging = false;
      _notify();
    }
  }

  Future<void> stopSharing() async {
    final releaseReservation = _screenReserved || sharing;
    ++_screenGeneration;
    sharing = false;
    _screenReserved = false;
    if (media is ScreenShareMedia) {
      await (media as ScreenShareMedia).stopScreenShare();
    }
    try {
      if (releaseReservation && !ended && _sameSession) {
        await api.post('/front/api/meeting/screen-share/stop', {
          'meeting_id': id,
        });
      }
    } catch (_) {
      // Local screen share is already stopped.
    }
    _notify();
  }

  Future<void> manage(String action, [Json fields = const {}]) async {
    if (ended || _disposed || !_sameSession) {
      throw const ApiError('会议已结束或登录状态已改变');
    }
    if (['kick', 'mute-all', 'end', 'force-stop'].contains(action) && !host) {
      throw const ApiError('仅主持人可以执行此操作');
    }
    const routes = {
      'kick': '/front/api/meeting/kick',
      'mute-all': '/front/api/meeting/mute-all',
      'end': '/front/api/meeting/end',
      'rename': '/front/api/meeting/participant/rename',
      'force-stop': '/front/api/meeting/screen-share/force-stop',
    };
    final route = routes[action];
    if (route == null) throw const ApiError('不支持此操作');
    await api.post(route, {...fields, 'meeting_id': id});
    if (action == 'end') {
      await finish('你已结束会议');
    } else {
      await refresh();
    }
  }

  void toggleMute() {
    if (!connected || ended || _disposed || !_sameSession) return;
    muted = !muted;
    media.mute(muted);
    _notify();
  }

  void toggleSpeaker() {
    if (!connected || ended || _disposed || !_sameSession) return;
    speaker = !speaker;
    media.speaker(speaker);
    _notify();
  }

  void toggleCamera() {
    if (!connected || ended || _disposed || !_sameSession) return;
    camera = !camera;
    media.camera(camera);
    _notify();
  }

  Future<void> finish(String message) async {
    // Server already ended/expired/removed membership, so no leave mutation
    // should be issued later by the navigation/dispose cleanup.
    _membershipReleased = true;
    await _closeLocal(message);
  }

  Future<void> _closeLocal(String message) =>
      _closing ??= _doCloseLocal(message);

  Future<void> _doCloseLocal(String message) async {
    ++_screenGeneration;
    sharing = false;
    _screenReserved = false;
    ended = true;
    connected = false;
    error = message;
    _poll?.cancel();
    try {
      await media.disconnect();
    } finally {
      media.clearViews();
      _notify();
    }
  }

  Future<void> leave() =>
      _leaving ??= _leave().whenComplete(() => _leaving = null);

  Future<void> _leave() async {
    try {
      await _closeLocal('已离开会议');
    } finally {
      if (!_membershipReleased && _sameSession) {
        try {
          // The existing endpoint atomically clears only this user's screen
          // ownership. Never force-stop a subsequent presenter's screen.
          await api.post('/front/api/meeting/leave', {'meeting_id': id});
          _membershipReleased = true;
        } on ApiError catch (error) {
          if (error.code == 404) {
            _membershipReleased = true;
          } else {
            rethrow;
          }
        }
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _poll?.cancel();
    _events.cancel();
    unawaited(leave().catchError((Object _) {}));
    super.dispose();
  }
}
