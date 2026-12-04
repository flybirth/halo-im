import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:permission_handler/permission_handler.dart';
import 'package:tencent_rtc_sdk/trtc_cloud.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_def.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_listener.dart';
import 'package:tencent_rtc_sdk/tx_device_manager.dart';

import '../calls/media_policy.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'live_controller.dart';

/// Starts an in-flight cohost room release. Call it before a call asks for
/// permissions or opens a network request. The room exit itself is synchronous.
Future<void> Function()? yieldLiveCohostRoom;

/// One chain per stream. Leaving a watch page and requesting again are
/// different session objects; an older leave must still finish before the
/// next request or it clears the new application.
final _cohostMutations = <String, Future<void>>{};

/// One person sitting on this live. Phone guests are audio; the name is the seat.
class LiveSeat {
  const LiveSeat({
    required this.userId,
    required this.rtcUserId,
    required this.name,
  });

  final String userId;
  final String rtcUserId;
  final String name;
}

List<LiveSeat> liveSeats(Object? raw) {
  if (raw is! List) return const [];
  final seats = <LiveSeat>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final name = '${item['name'] ?? ''}'.trim();
    final userId = '${item['user_id'] ?? ''}';
    if (userId.isEmpty && name.isEmpty) continue;
    seats.add(
      LiveSeat(
        userId: userId,
        rtcUserId: '${item['rtc_user_id'] ?? ''}',
        name: name.isEmpty ? '连麦' : name,
      ),
    );
  }
  return seats;
}

Future<void> _enqueueCohost(String streamId, Future<void> Function() action) {
  final previous = _cohostMutations[streamId] ?? Future<void>.value();
  final run = previous.catchError((Object _) {}).then((_) => action());
  _cohostMutations[streamId] = run.catchError((Object _) {});
  return run;
}

class LiveCohostSession extends ChangeNotifier {
  LiveCohostSession({
    required this.api,
    required this.live,
    required this.streamId,
    required this.mediaBusy,
  });

  final BusinessApi api;
  final LiveController live;
  final String streamId;
  final bool Function() mediaBusy;

  String status = 'none';
  String hostRtcUserId = '';
  String error = '';
  String notice = '';
  bool busy = false, joined = false, muted = false;
  int? remoteView;
  List<LiveSeat> speakers = const [];
  String _busyLabel = '等待';
  String _remoteUser = '';
  bool _remoteScreen = false;

  TRTCCloud? _cloud;
  TRTCCloudListener? _listener;
  Completer<void>? _entered;
  Timer? _poll, _heartbeat;
  int _epoch = 0;
  int? _boundRemote;
  bool _roomRequested = false, _seatOpen = false, _closed = false;

  String get actionLabel {
    if (busy) return _busyLabel == '发送' ? '正在发送申请' : '处理中…';
    if (joined || status == 'active') return '退出连麦';
    if (status == 'pending') return '撤回申请';
    if (status == 'approved') return '确认开麦';
    return '申请连麦';
  }

  /// Two-character toolbar label. The phone bar also holds 聊天 and 邀请.
  String get compactLabel {
    if (busy) return _busyLabel;
    if (joined || status == 'active') return '退出';
    if (status == 'pending') return '撤回';
    if (status == 'approved') return '开麦';
    return '连麦';
  }

  /// One host decision since the last time the page showed it.
  String consumeNotice() {
    final message = notice;
    notice = '';
    return message;
  }

  late final Future<void> Function() _yield = yieldToCall;

  void bind() {
    yieldLiveCohostRoom = _yield;
  }

  void unbind() {
    if (identical(yieldLiveCohostRoom, _yield)) yieldLiveCohostRoom = null;
  }

  void bindRemote(int viewId) {
    remoteView = viewId;
    _boundRemote = null;
    _bindRemote();
  }

  /// RTC id for an active guest, used when that guest is the one sharing.
  String rtcFor(String userId) {
    if (userId.isEmpty) return '';
    for (final seat in speakers) {
      if (seat.userId == userId && seat.rtcUserId.isNotEmpty) {
        return seat.rtcUserId;
      }
    }
    return '';
  }

  /// Main picture while this phone is on the mic. [screen] selects the sub stream.
  void showRemote({required String userId, required bool screen}) {
    if (userId.isEmpty) return;
    if (_remoteUser == userId &&
        _remoteScreen == screen &&
        _boundRemote == remoteView &&
        remoteView != null) {
      return;
    }
    final cloud = _cloud;
    if (cloud != null &&
        _remoteUser.isNotEmpty &&
        (_remoteUser != userId || _remoteScreen != screen)) {
      try {
        cloud.stopRemoteView(
          _remoteUser,
          _remoteScreen ? TRTCVideoStreamType.sub : TRTCVideoStreamType.big,
        );
      } catch (_) {}
    }
    _remoteUser = userId;
    _remoteScreen = screen;
    _boundRemote = null;
    _bindRemote();
  }

  Future<void> primaryAction() {
    if (joined || status == 'active' || status == 'pending') return leave();
    if (status == 'approved') return confirm();
    return request();
  }

  Future<void> request() async {
    if (_closed || busy) return;
    if (mediaBusy()) throw const ApiError('请先结束通话或会议');
    _busyLabel = '发送';
    busy = true;
    error = '';
    _changed();
    try {
      await _enqueueCohost(streamId, () async {
        if (_closed) return;
        final previous = status;
        final state = objectMap(
          await api.post('/front/api/live/interaction', {
            'stream_id': streamId,
            'action': 'request',
          }),
        );
        if (_closed) return;
        _apply(state);
        _seatOpen = true;
        if (status == 'pending' && previous != 'pending') {
          notice = '已发送连麦申请';
        }
        _ensurePoll();
      });
    } finally {
      busy = false;
      _busyLabel = '等待';
      _changed();
    }
  }

  Future<void> confirm() async {
    if (_closed || busy || status != 'approved') return;
    if (mediaBusy()) throw const ApiError('请先结束通话或会议');
    _busyLabel = '等待';
    busy = true;
    error = '';
    _changed();
    var publishing = false;
    var holding = false;
    try {
      if (!await Permission.microphone.request().isGranted) {
        throw const ApiError('请在系统设置中允许麦克风权限后重试');
      }
      if (_closed || mediaBusy()) throw const ApiError('请先结束通话或会议');
      await live.setHoldPlayback(true);
      holding = true;
      final joinedBody = objectMap(
        await api.post('/front/api/live/join', {
          'stream_id': streamId,
          'mode': 'cohost',
        }),
      );
      publishing = true;
      if (_closed || mediaBusy()) throw const ApiError('请先结束通话或会议');
      _seatOpen = true;
      final credentials = objectMap(joinedBody['tencent_credentials']);
      if (intValue(credentials['sdkAppID']) <= 0 ||
          '${credentials['userSig']}'.isEmpty) {
        throw const ApiError('连麦凭证缺失');
      }
      await _enter(credentials);
      if (_closed) return;
      joined = true;
      status = 'active';
      await _refreshHost();
      _startHeartbeat();
      _ensurePoll();
    } catch (error) {
      // A denied permission happens before the seat is taken. Keep the
      // approval so the next tap can open the microphone.
      if (publishing) {
        await leave();
      } else if (holding) {
        await live.setHoldPlayback(false);
      }
      rethrow;
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> refresh() async {
    if (_closed || busy) return;
    try {
      final state = objectMap(
        await api.get('/front/api/live/interaction', {'stream_id': streamId}),
      );
      if (_closed) return;
      _apply(state);
      if (joined && !const {'approved', 'active'}.contains(status)) {
        await leave();
        return;
      }
      if (!const {'pending', 'approved', 'active'}.contains(status) &&
          !joined) {
        _poll?.cancel();
        _poll = null;
      }
      _changed();
    } catch (_) {
      // A missed poll must not drop an open microphone.
    }
  }

  Future<void> leave() async {
    _stopTimers();
    _exitRoomNow();
    joined = false;
    muted = false;
    status = 'none';
    hostRtcUserId = '';
    _changed();
    await _enqueueCohost(streamId, _serverLeave);
    if (!_closed) {
      await live.setHoldPlayback(false);
      _changed();
    }
  }

  /// Leaves the shared TRTC room before a call or meeting takes it.
  /// Does not destroy the process-wide TRTC instance.
  Future<void> yieldToCall() async {
    _stopTimers();
    _exitRoomNow();
    joined = false;
    muted = false;
    status = 'none';
    hostRtcUserId = '';
    await _enqueueCohost(streamId, _serverLeave);
    if (!_closed) {
      await live.setHoldPlayback(false);
      _changed();
    }
  }

  Future<void> close() {
    _closed = true;
    _stopTimers();
    _exitRoomNow();
    unbind();
    return _enqueueCohost(streamId, _serverLeave);
  }

  void toggleMute() {
    if (!joined) return;
    muted = !muted;
    _cloud?.muteLocalAudio(muted);
    _changed();
  }

  void _apply(Json state) {
    final next = '${state['cohost_status'] ?? 'none'}';
    if (next.isNotEmpty) {
      final message = hostNotice(status, next);
      if (message.isNotEmpty) notice = message;
      status = next;
    }
    final host = '${state['host_rtc_user_id'] ?? ''}';
    if (host.isNotEmpty) {
      hostRtcUserId = host;
      _bindRemote();
    }
    if (state.containsKey('participants')) {
      speakers = liveSeats(state['participants']);
    }
  }

  void _ensurePoll() {
    _poll ??= Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(refresh());
    });
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_seatOpen || _closed) return;
      unawaited(
        api
            .post('/front/api/live/cohost/heartbeat', {'stream_id': streamId})
            .catchError((_) => null),
      );
    });
  }

  void _stopTimers() {
    _poll?.cancel();
    _heartbeat?.cancel();
    _poll = null;
    _heartbeat = null;
  }

  Future<void> _refreshHost() async {
    try {
      final state = objectMap(
        await api.get('/front/api/live/interaction', {'stream_id': streamId}),
      );
      if (!_closed) _apply(state);
    } catch (_) {}
  }

  Future<void> _enter(Json credentials) async {
    final epoch = ++_epoch;
    final cloud = await TRTCCloud.sharedInstance();
    if (_closed || mediaBusy() || epoch != _epoch) {
      throw const ApiError('请先结束通话或会议');
    }
    final entered = Completer<void>();
    _entered = entered;
    _cloud = cloud;
    final listener = TRTCCloudListener(
      onEnterRoom: (result) {
        if (epoch != _epoch) return;
        if (result < 0) {
          if (!entered.isCompleted) {
            entered.completeError(const ApiError('连麦连接失败'));
          }
          return;
        }
        cloud.startLocalAudio(TRTCAudioQuality.defaultMode);
        try {
          cloud.getDeviceManager().setAudioRoute(TXAudioRoute.speakerPhone);
        } catch (_) {}
        _bindRemote();
        if (!entered.isCompleted) entered.complete();
      },
      onUserVideoAvailable: (userId, available) {
        if (epoch != _epoch || !available) return;
        if (userId == hostRtcUserId) _bindRemote();
      },
      onError: (code, message) {
        if (epoch != _epoch ||
            entered.isCompleted ||
            localAudioDeviceError(code)) {
          return;
        }
        entered.completeError(const ApiError('连麦连接失败'));
      },
    );
    _listener = listener;
    cloud.registerListener(listener);
    if (epoch != _epoch || _closed || mediaBusy()) {
      _exitRoomNow();
      throw const ApiError('请先结束通话或会议');
    }
    _roomRequested = true;
    cloud.enterRoom(
      TRTCParams(
        sdkAppId: intValue(credentials['sdkAppID']),
        userId: '${credentials['userID']}',
        userSig: '${credentials['userSig']}',
        roomId: intValue(credentials['roomID']),
        role: TRTCRoleType.anchor,
      ),
      TRTCAppScene.live,
    );
    try {
      await entered.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      _exitRoomNow();
      rethrow;
    }
  }

  void _bindRemote() {
    final view = remoteView;
    final cloud = _cloud;
    final user = _remoteUser.isNotEmpty ? _remoteUser : hostRtcUserId;
    if (cloud == null || view == null || user.isEmpty || _boundRemote == view) {
      return;
    }
    final stream = _remoteScreen
        ? TRTCVideoStreamType.sub
        : TRTCVideoStreamType.big;
    try {
      cloud.setRemoteRenderParams(
        user,
        stream,
        TRTCRenderParams(
          fillMode: TRTCVideoFillMode.fit,
          mirrorType: TRTCVideoMirrorType.disable,
        ),
      );
    } catch (_) {}
    cloud.startRemoteView(user, stream, view);
    _remoteUser = user;
    _boundRemote = view;
  }

  void _exitRoomNow() {
    ++_epoch;
    final pending = _entered;
    _entered = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(const ApiError('连麦已结束'));
    }
    final requested = _roomRequested;
    _roomRequested = false;
    _boundRemote = null;
    _remoteUser = '';
    _remoteScreen = false;
    final cloud = _cloud;
    final listener = _listener;
    _listener = null;
    if (cloud == null) return;
    try {
      cloud.stopLocalAudio();
    } catch (_) {}
    try {
      cloud.stopLocalPreview();
    } catch (_) {}
    try {
      cloud.stopAllRemoteView();
    } catch (_) {}
    if (requested) {
      try {
        cloud.exitRoom();
      } catch (_) {}
    }
    if (listener != null) {
      try {
        cloud.unRegisterListener(listener);
      } catch (_) {}
    }
  }

  Future<void> _serverLeave() async {
    if (!_seatOpen) return;
    try {
      await api.post('/front/api/live/cohost/leave', {'stream_id': streamId});
      _seatOpen = false;
    } catch (error) {
      // A closed page cannot show this. The next request still runs after it
      // and reads whatever the server kept.
      if (!_closed) {
        this.error = error is ApiError ? error.message : '连麦状态没有同步，请再试一次';
      }
    }
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }
}

/// What the phone should say when the host changes this seat.
String hostNotice(String previous, String next) {
  if (next.isEmpty || next == previous) return '';
  switch (next) {
    case 'approved':
      return '主播已同意，点开麦加入';
    case 'rejected':
      return '主播没有同意这次连麦';
    case 'revoked':
      return '主播已将你移出连麦';
    case 'expired':
      return '连麦已超时，请重新申请';
    default:
      return '';
  }
}
