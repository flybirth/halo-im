import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:tencent_rtc_sdk/trtc_cloud_def.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_listener.dart';
import 'package:tencent_rtc_sdk/tx_device_manager.dart';

import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'call_controller.dart';
import 'call_permissions.dart';
import 'media_policy.dart';
import 'trtc_platform.dart';

export 'call_permissions.dart' show requestCallPermissions;

/// Every release phase is attempted even if an SDK/native bridge fails. Report
/// the first error only after the remaining tracks/services have been closed.
Future<void> releaseMediaResources(
  Iterable<FutureOr<void> Function()> phases, {
  Duration phaseTimeout = const Duration(seconds: 10),
}) async {
  Object? firstError;
  StackTrace? firstStack;
  for (final phase in phases) {
    try {
      await Future<void>.sync(phase).timeout(phaseTimeout);
    } catch (error, stack) {
      firstError ??= error;
      firstStack ??= stack;
    }
  }
  if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
}

class TencentCallMedia implements CallMedia, ScreenShareMedia {
  TencentCallMedia({
    Future<TRTCCloud> Function()? createCloud,
    bool? isIOS,
    bool? isAndroid,
    this.mediaChannel = const MethodChannel('linkx/media'),
    this.screenChannel = const MethodChannel('linkx/screen-share'),
    this.captureChannel = const MethodChannel('linkx/callkit'),
  }) : _createCloud = createCloud ?? TRTCCloud.sharedInstance,
       _isIOS = isIOS ?? (!kIsWeb && Platform.isIOS),
       _isAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid) {
    if (kIsWeb) return;
    screenChannel.setMethodCallHandler((call) async {
      if (call.method != 'stopped' || !_isIOS) return;
      _sharing = false;
      _preparingScreen = false;
      if (_screenStarted != null && !_screenStarted!.isCompleted) {
        _screenStarted!.completeError(const ApiError('屏幕共享已取消'));
      }
      _events.add(
        CallMediaEvent('screen-stopped', message: '${call.arguments ?? ''}'),
      );
    });
    _permissionSub = callPermissionUpdates.listen((update) {
      if (!_ready || !_video || !update.camera) return;
      _cameraAuthorized = true;
      _boundLocal = null;
      _cloud?.muteLocalVideo(TRTCVideoStreamType.big, false);
      _bindLocal();
    });
  }
  StreamSubscription<CallPermissionUpdate>? _permissionSub;
  final Future<TRTCCloud> Function() _createCloud;
  final bool _isIOS, _isAndroid;
  final MethodChannel screenChannel, mediaChannel, captureChannel;
  final _events = StreamController<CallMediaEvent>.broadcast();
  @override
  Stream<CallMediaEvent> get events => _events.stream;
  TRTCCloud? _cloud;
  TRTCCloudListener? _listener;
  Json? _screenCredentials;
  Completer<void>? _entered, _exited;
  Completer<void>? _screenStarted;
  bool _sharing = false;
  bool _preparingScreen = false;
  int _screenGeneration = 0;
  Future<void>? _closing;
  bool _roomRequested = false, _ready = false, _video = false, _front = true;
  bool _localAudioStarted = false;
  bool _meetingMic = false;
  bool _wantMuted = false;
  bool _micReady = false;
  bool _micFailed = false;
  int _micRestarts = 0;
  int _micGeneration = 0;
  Timer? _micRetry;
  Timer? _speakerRetry;
  bool _speakerOn = true;
  Future<void>? _restarting;
  int? _localView;
  int _epoch = 0;
  int _cameraGeneration = 0;
  bool _cameraAuthorized = false;
  Future<void> _cameraCommands = Future.value();
  final _remoteViews = <String, int>{};
  final _available = <String>{};
  final _boundRemote = <String, int>{};
  final _screenViews = <String, int>{}, _boundScreens = <String, int>{};
  final _screenAvailable = <String>{};
  final _screenTypes = <String, TRTCVideoStreamType>{};
  int? _boundLocal;

  @override
  Future<void> connect(Json credentials, {required bool video}) async {
    await disconnect();
    final epoch = ++_epoch;
    _meetingMic = credentials['linkx_meeting_mic'] == true;
    // Meetings enter with the microphone closed. Calls leave this false so
    // an answered call still publishes audio.
    if (_meetingMic) _wantMuted = true;
    final provider =
        '${credentials['mediaProvider'] ?? credentials['media_provider'] ?? 'tencent'}';
    if (provider != 'tencent' ||
        intValue(credentials['sdkAppID']) <= 0 ||
        intValue(credentials['roomID']) <= 0 ||
        '${credentials['userID'] ?? ''}'.isEmpty ||
        '${credentials['userSig'] ?? ''}'.isEmpty) {
      throw const ApiError('TRTC 凭据不完整或媒体线路不匹配');
    }
    final rawScreen = credentials['tencent_screen_credentials'];
    _screenCredentials = rawScreen is Map
        ? Map<String, dynamic>.from(rawScreen)
        : null;
    final cloud = await _createCloud();
    if (epoch != _epoch) throw const ApiError('通话已取消');
    _cloud = cloud;
    _video = video;
    _cameraAuthorized = !_isAndroid;
    if (_isAndroid) {
      try {
        await mediaChannel
            .invokeMethod<void>('callSession', {
              'active': true,
              'video': video,
              // A meeting does not capture until the user opens a device.
              if (_meetingMic) 'captureMic': false,
            })
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        if (epoch == _epoch) await disconnect();
        rethrow;
      }
      if (epoch != _epoch) {
        // disconnect already cancelled this native request. Never stop the
        // foreground service of a replacement call that may now own it.
        throw const ApiError('通话已取消');
      }
      _cameraAuthorized = video;
    }
    final entered = Completer<void>();
    _entered = entered;
    // Attach handlers before joining. Views may be created before or after
    // tracks appear; both paths feed the same idempotent binding operation.
    final listener = TRTCCloudListener(
      onEnterRoom: (result) {
        if (epoch != _epoch) return;
        if (result < 0) {
          if (!_entered!.isCompleted) {
            _entered!.completeError(
              ApiError('TRTC 进入房间失败：$result', code: result),
            );
          }
        } else {
          _ready = true;
          cloud.setAudioCaptureVolume(100);
          cloud.setAudioPlayoutVolume(100);
          cloud.muteAllRemoteAudio(false);
          if (!_localAudioStarted && !(_meetingMic && _wantMuted)) {
            // One start on the instance that just entered. A second
            // startLocalAudio without stopLocalAudio publishes silence.
            // iOS used to skip this and wait for Swift. That call never ran,
            // so the room stayed capture-off. Do not setAudioRoute on iOS:
            // CallKit owns the route, and that call fails with -1321.
            // Meetings skip this while muted. The user opens the mic later.
            _localAudioStarted = true;
            _micReady = false;
            cloud.startLocalAudio(TRTCAudioQuality.speech);
            if (_meetingMic) _scheduleMicRetry(epoch);
            // Opening the mic on Android lands on the earpiece. The route has
            // to be applied again after that unit exists. iOS stays with CallKit.
            if (!_isIOS) _scheduleSpeaker(epoch);
          } else if (!_isIOS) {
            _scheduleSpeaker(epoch);
          }
          _bindLocal();
          for (final id in _available) {
            _bindRemote(id);
          }
          for (final id in _screenAvailable) {
            _bindScreen(id);
          }
          if (!_entered!.isCompleted) _entered!.complete();
        }
      },
      onExitRoom: (reason) {
        if (_exited != null && !_exited!.isCompleted) _exited!.complete();
        // A same-user kick after a crash can drop this join while the meeting
        // screen still looks connected. Our own exit already cleared _ready.
        if (epoch != _epoch || !_ready) return;
        _ready = false;
        _micReady = false;
        _localAudioStarted = false;
        _events.add(
          CallMediaEvent('error', message: '媒体连接已断开，请重新连接', code: reason),
        );
      },
      onMicDidReady: () {
        if (epoch != _epoch) return;
        if (!_isIOS) _scheduleSpeaker(epoch);
        if (!_meetingMic) return;
        // A mute that stopped the capture can still deliver this callback.
        // Applying it would mark a closed microphone as open.
        if (_wantMuted || !_localAudioStarted) return;
        _micReady = true;
        _micFailed = false;
        _micRetry?.cancel();
        cloud.muteLocalAudio(_wantMuted);
      },
      onError: (code, message) {
        if (epoch != _epoch) return;
        // -1302 is a mic that did not open. Ignoring it leaves the meeting
        // looking unmuted while publishing silence. One restart, not a loop.
        if (code == -1302 && _meetingMic) {
          _micReady = false;
          _micFailed = true;
          _localAudioStarted = false;
          if (!_wantMuted) _restartMeetingMic();
          return;
        }
        if (localAudioDeviceError(code)) return;
        final error = ApiError('音视频连接异常（$code）：$message', code: code);
        if (_entered != null && !_entered!.isCompleted) {
          _entered!.completeError(error);
        } else {
          _events.add(
            CallMediaEvent('error', message: error.message, code: code),
          );
        }
      },
      onUserVideoAvailable: (id, available) {
        if (epoch != _epoch) return;
        // Old iOS publishes ReplayKit from a separate screen_ user on main.
        if (id.startsWith('screen_')) {
          // Legacy clients also publish this identity on substream. A main
          // camera-off callback must not tear down the active screen track.
          if (_screenTypes[id] == TRTCVideoStreamType.sub) return;
          if (available) {
            if (_screenTypes[id] != TRTCVideoStreamType.big) {
              _boundScreens.remove(id);
            }
            _screenTypes[id] = TRTCVideoStreamType.big;
            _screenAvailable.add(id);
            _bindScreen(id);
          } else {
            _screenAvailable.remove(id);
            _screenTypes.remove(id);
            _boundScreens.remove(id);
            cloud.stopRemoteView(id, TRTCVideoStreamType.big);
          }
          _events.add(
            CallMediaEvent('screen', userId: id, available: available),
          );
          return;
        }
        if (available) {
          _available.add(id);
          _bindRemote(id);
        } else {
          _available.remove(id);
          _boundRemote.remove(id);
          cloud.stopRemoteView(id, TRTCVideoStreamType.big);
        }
        _events.add(CallMediaEvent('video', userId: id, available: available));
      },
      onUserAudioAvailable: (id, available) {
        if (epoch != _epoch) return;
        // A screen-share identity can publish system audio. That is not a mic.
        if (id.startsWith('screen_')) return;
        _events.add(CallMediaEvent('audio', userId: id, available: available));
      },
      onRemoteUserLeaveRoom: (id, _) {
        if (epoch != _epoch) return;
        _available.remove(id);
        _boundRemote.remove(id);
        _screenAvailable.remove(id);
        _screenTypes.remove(id);
        _boundScreens.remove(id);
        _events.add(CallMediaEvent('remote-left', userId: id));
      },
      onUserSubStreamAvailable: (id, available) {
        if (epoch != _epoch) return;
        if (!available && _screenTypes[id] == TRTCVideoStreamType.big) return;
        if (available) {
          if (_screenTypes[id] != TRTCVideoStreamType.sub) {
            _boundScreens.remove(id);
          }
          _screenTypes[id] = TRTCVideoStreamType.sub;
          _screenAvailable.add(id);
          _bindScreen(id);
        } else {
          _screenAvailable.remove(id);
          _screenTypes.remove(id);
          _boundScreens.remove(id);
          cloud.stopRemoteView(id, TRTCVideoStreamType.sub);
        }
        _events.add(CallMediaEvent('screen', userId: id, available: available));
      },
      onScreenCaptureStarted: () {
        if (epoch != _epoch) return;
        if (!_preparingScreen && !_sharing) {
          cloud.stopScreenCapture();
          return;
        }
        _sharing = true;
        if (_screenStarted != null && !_screenStarted!.isCompleted) {
          _screenStarted!.complete();
        }
      },
      onScreenCaptureStopped: (reason) {
        if (epoch == _epoch) {
          _sharing = false;
          if (_screenStarted != null && !_screenStarted!.isCompleted) {
            _screenStarted!.completeError(const ApiError('屏幕共享已取消'));
          }
          _events.add(CallMediaEvent('screen-stopped', message: '$reason'));
          if (_isIOS) {
            _preparingScreen = false;
            unawaited(
              screenChannel.invokeMethod<void>('cancel').catchError((_) {}),
            );
            _bindLocal();
          }
        }
      },
      onConnectionLost: () {
        if (epoch == _epoch) _events.add(const CallMediaEvent('reconnecting'));
      },
      onConnectionRecovery: () {
        if (epoch != _epoch) return;
        _events.add(const CallMediaEvent('reconnected'));
      },
    );
    _listener = listener;
    cloud.registerListener(listener);
    _roomRequested = true;
    if (_meetingMic && _isIOS) {
      // A crash leaves the ReplayKit extension holding the session. Stop that
      // broadcast. Do not activate playAndRecord here: that turns the
      // microphone on before the user opens it. Unmute prepares the session.
      try {
        await screenChannel
            .invokeMethod<void>('cancel')
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
      if (epoch != _epoch) throw const ApiError('通话已取消');
    }
    cloud.enterRoom(
      TRTCParams(
        sdkAppId: intValue(credentials['sdkAppID']),
        userId: '${credentials['userID']}',
        userSig: '${credentials['userSig']}',
        roomId: intValue(credentials['roomID']),
      ),
      video ? TRTCAppScene.videoCall : TRTCAppScene.audioCall,
    );
    try {
      await entered.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      if (epoch == _epoch) await disconnect();
      rethrow;
    }
  }

  void _bindLocal() {
    if (!_ready ||
        !_video ||
        !_cameraAuthorized ||
        (_isIOS && (_preparingScreen || _sharing)) ||
        _localView == null ||
        _boundLocal == _localView) {
      return;
    }
    _cloud!.startLocalPreview(_front, _localView);
    _boundLocal = _localView;
  }

  void _bindRemote(String id) {
    final view = _remoteViews[id];
    if (!_ready ||
        !_available.contains(id) ||
        view == null ||
        _boundRemote[id] == view) {
      return;
    }
    _cloud!.startRemoteView(id, TRTCVideoStreamType.big, view);
    _boundRemote[id] = view;
  }

  @override
  void clearViews() {
    _localView = null;
    _remoteViews.clear();
    _boundLocal = null;
    _boundRemote.clear();
    _screenViews.clear();
    _boundScreens.clear();
  }

  void bindScreen(String userId, int viewId) {
    _screenViews[userId] = viewId;
    _bindScreen(userId);
  }

  void _bindScreen(String id) {
    final view = _screenViews[id];
    if (!_ready ||
        !_screenAvailable.contains(id) ||
        view == null ||
        _boundScreens[id] == view) {
      return;
    }
    _cloud!.startRemoteView(
      id,
      _screenTypes[id] ?? TRTCVideoStreamType.sub,
      view,
    );
    _boundScreens[id] = view;
  }

  @override
  void bindLocal(int viewId) {
    _localView = viewId;
    _bindLocal();
  }

  @override
  void bindRemote(String userId, int viewId) {
    _remoteViews[userId] = viewId;
    _bindRemote(userId);
  }

  @override
  void mute(bool value) {
    _wantMuted = value;
    if (!_ready) return;
    // Calls apply mute immediately. CallKit owns that capture, and restarting
    // it here publishes silence. Meetings defer mute until the unit exists:
    // muteLocalAudio before onMicDidReady leaves the mic closed for the room.
    if (!_meetingMic) {
      _cloud?.muteLocalAudio(value);
      return;
    }
    if (value) {
      if (!_localAudioStarted) return;
      if (_micReady) _cloud?.muteLocalAudio(true);
      _cloud?.stopLocalAudio();
      _localAudioStarted = false;
      _micReady = false;
      _micFailed = false;
      unawaited(_syncMeetingCapture(false));
      return;
    }
    if (_micReady && _localAudioStarted) {
      _cloud?.muteLocalAudio(false);
      return;
    }
    if (!_localAudioStarted) {
      _startMeetingMic();
      return;
    }
    if (_micRestarts == 0 && !_micFailed) return;
    _restartMeetingMic(fromUser: true);
  }

  /// Opens a meeting microphone the user just turned on. Failure recovery
  /// uses [_restartMeetingMic], which counts attempts. A normal unmute must
  /// not consume that count.
  void _startMeetingMic() {
    final cloud = _cloud;
    if (cloud == null || !_ready || !_meetingMic || _restarting != null) {
      return;
    }
    final epoch = _epoch;
    final generation = ++_micGeneration;
    _restarting = _openMeetingMic(epoch, cloud).whenComplete(() {
      if (generation == _micGeneration) _restarting = null;
    });
  }

  Future<void> _syncMeetingCapture(bool captureMic) async {
    if (!_isAndroid || !_meetingMic || !_ready) return;
    try {
      await mediaChannel
          .invokeMethod<void>('callSession', {
            'active': true,
            'video': _video && _cameraAuthorized,
            'captureMic': captureMic,
          })
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  void _scheduleMicRetry(int epoch) {
    _micRetry?.cancel();
    _micRetry = Timer(const Duration(milliseconds: 1200), () {
      if (epoch != _epoch || !_ready || _micReady || _wantMuted || _micFailed) {
        return;
      }
      _restartMeetingMic();
    });
  }

  /// stop then one start. A second startLocalAudio without the stop publishes
  /// silence, so this never runs over a capture that already became ready.
  void _restartMeetingMic({bool fromUser = false}) {
    if (_restarting != null) return;
    if (_micRestarts >= (fromUser ? 2 : 1)) return;
    final cloud = _cloud;
    if (cloud == null || !_ready || !_meetingMic) return;
    final epoch = _epoch;
    final generation = ++_micGeneration;
    _micRestarts++;
    _restarting = _openMeetingMic(epoch, cloud).whenComplete(() {
      if (generation == _micGeneration) _restarting = null;
    });
  }

  Future<void> _prepareMeetingCapture() async {
    if (!_meetingMic || !_isIOS) return;
    try {
      await captureChannel
          .invokeMethod<void>('prepareCapture')
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> _openMeetingMic(int epoch, TRTCCloud cloud) async {
    await _prepareMeetingCapture();
    if (epoch != _epoch || !_ready || !identical(_cloud, cloud)) return;
    if (_wantMuted) return;
    await _syncMeetingCapture(true);
    if (epoch != _epoch || !_ready || !identical(_cloud, cloud) || _wantMuted) {
      if (_wantMuted) unawaited(_syncMeetingCapture(false));
      return;
    }
    _micReady = false;
    _micFailed = false;
    cloud.stopLocalAudio();
    _localAudioStarted = true;
    cloud.startLocalAudio(TRTCAudioQuality.speech);
    if (!_isIOS) _scheduleSpeaker(epoch);
  }

  @override
  void speaker(bool value) {
    _speakerOn = value;
    _scheduleSpeaker(_epoch);
  }

  /// CallKit owns the iOS route. setAudioRoute fails with -1321 and mutes
  /// the call. Android's communication mode plays the earpiece until both
  /// TRTC and AudioManager are told again after the mic opens.
  void _scheduleSpeaker(int epoch) {
    if (epoch != _epoch || !_ready || _isIOS) return;
    _cloud?.getDeviceManager().setAudioRoute(
      _speakerOn ? TXAudioRoute.speakerPhone : TXAudioRoute.earpiece,
    );
    if (_isAndroid) {
      unawaited(
        mediaChannel
            .invokeMethod<void>('speakerRoute', {'speaker': _speakerOn})
            .catchError((Object _) {}),
      );
    }
    _speakerRetry?.cancel();
    _speakerRetry = Timer(const Duration(milliseconds: 500), () {
      if (epoch != _epoch || !_ready || _isIOS) return;
      _cloud?.getDeviceManager().setAudioRoute(
        _speakerOn ? TXAudioRoute.speakerPhone : TXAudioRoute.earpiece,
      );
      if (!_isAndroid) return;
      unawaited(
        mediaChannel
            .invokeMethod<void>('speakerRoute', {'speaker': _speakerOn})
            .catchError((Object _) {}),
      );
    });
  }

  @override
  void camera(bool value) {
    if (value && _video && _cameraAuthorized) {
      _cloud?.muteLocalVideo(TRTCVideoStreamType.big, false);
      if (_boundLocal != _localView) _bindLocal();
      return;
    }
    _video = value;
    final generation = ++_cameraGeneration;
    if (!_ready) return;
    if (!value) {
      _cameraAuthorized = false;
      _cloud?.muteLocalVideo(TRTCVideoStreamType.big, true);
      _cloud?.stopLocalPreview();
      _boundLocal = null;
      if (_meetingMic) {
        unawaited(_syncMeetingCapture(_localAudioStarted && !_wantMuted));
      }
      return;
    }
    if (!_isAndroid) {
      _cameraAuthorized = true;
      _cloud?.muteLocalVideo(TRTCVideoStreamType.big, false);
      _bindLocal();
      return;
    }
    _cameraAuthorized = false;
    final epoch = _epoch, cloud = _cloud;
    bool current() =>
        epoch == _epoch && generation == _cameraGeneration && _ready && _video;
    _cameraCommands = _cameraCommands.then((_) async {
      if (!current()) return;
      try {
        await mediaChannel
            .invokeMethod<void>('callSession', {
              'active': true,
              'video': true,
              if (_meetingMic) 'captureMic': !_wantMuted,
            })
            .timeout(const Duration(seconds: 10));
        if (!current()) return;
        _cameraAuthorized = true;
        cloud?.muteLocalVideo(TRTCVideoStreamType.big, false);
        _bindLocal();
      } catch (_) {
        if (!current()) return;
        _video = false;
        _cameraAuthorized = false;
        _events.add(
          const CallMediaEvent('error', message: '摄像头未开启，请返回应用前台并检查权限后重试'),
        );
      }
    });
  }

  @override
  void switchCamera() {
    _front = !_front;
    if (_ready) _cloud?.getDeviceManager().switchCamera(_front);
  }

  @override
  Future<void> startScreenShare() async {
    if (!_ready) throw const ApiError('媒体连接尚未建立');
    if (!kIsWeb && !_isAndroid && !_isIOS) {
      throw const ApiError('此平台不支持屏幕共享');
    }
    if (_sharing || _preparingScreen) throw const ApiError('屏幕共享正在启动');
    final generation = ++_screenGeneration;
    _preparingScreen = true;
    final pending = Completer<void>();
    _screenStarted = pending;
    // A stop/leave may arrive while the native picker is being prepared.
    unawaited(pending.future.catchError((_) {}));
    try {
      if (_isIOS) {
        // Same path as uni-app: a separate screen_ user joins this room and
        // publishes the system broadcast. The meeting user's camera stays up.
        final screen = _screenCredentials;
        final screenUser = '${screen?['userID'] ?? ''}';
        if (screen == null ||
            intValue(screen['sdkAppID']) <= 0 ||
            intValue(screen['roomID']) <= 0 ||
            !screenUser.startsWith('screen_') ||
            '${screen['userSig'] ?? ''}'.isEmpty) {
          throw const ApiError('屏幕共享凭证未配置');
        }
        await screenChannel.invokeMethod<void>('publish', {
          'sdkAppID': intValue(screen['sdkAppID']),
          'roomID': intValue(screen['roomID']),
          'userID': screenUser,
          'userSig': '${screen['userSig']}',
        });
        if (generation != _screenGeneration || !_ready) {
          throw const ApiError('屏幕共享已取消');
        }
        _sharing = true;
        if (!pending.isCompleted) pending.complete();
      } else {
        _cloud!.startScreenCapture(
          0,
          TRTCVideoStreamType.sub,
          TRTCVideoEncParam(
            videoFps: 10,
            videoBitrate: 1600,
            videoResolution: TRTCVideoResolution.res_1280_720,
            videoResolutionMode: TRTCVideoResolutionMode.portrait,
          ),
        );
      }
      await pending.future.timeout(const Duration(seconds: 45));
      if (generation != _screenGeneration || !_ready) {
        throw const ApiError('屏幕共享已取消');
      }
    } catch (_) {
      if (generation == _screenGeneration) await stopScreenShare();
      rethrow;
    } finally {
      if (identical(_screenStarted, pending)) _screenStarted = null;
      if (generation == _screenGeneration) _preparingScreen = false;
    }
  }

  @override
  Future<void> stopScreenShare() async {
    ++_screenGeneration;
    _preparingScreen = false;
    _sharing = false;
    if (_screenStarted != null && !_screenStarted!.isCompleted) {
      _screenStarted!.completeError(const ApiError('屏幕共享已取消'));
    }
    try {
      if (_isIOS) await screenChannel.invokeMethod<void>('cancel');
    } finally {
      if (!_isIOS) {
        _cloud?.stopScreenCapture();
        _bindLocal();
      }
    }
  }

  @override
  Future<void> disconnect() {
    if (_closing != null) return _closing!;
    _micRetry?.cancel();
    _micRetry = null;
    _speakerRetry?.cancel();
    _speakerRetry = null;
    _speakerOn = true;
    ++_micGeneration;
    _restarting = null;
    _meetingMic = false;
    _micReady = false;
    _micFailed = false;
    _wantMuted = false;
    _micRestarts = 0;
    ++_epoch;
    ++_cameraGeneration;
    _cameraAuthorized = false;
    if (_entered != null && !_entered!.isCompleted) {
      _entered!.completeError(const ApiError('通话已取消'));
    }
    _ready = false;
    _localAudioStarted = false;
    ++_screenGeneration;
    _preparingScreen = false;
    _sharing = false;
    if (_screenStarted != null && !_screenStarted!.isCompleted) {
      _screenStarted!.completeError(const ApiError('会议已结束'));
    }
    _available.clear();
    _boundRemote.clear();
    _screenAvailable.clear();
    _screenTypes.clear();
    _boundScreens.clear();
    _boundLocal = null;
    final cloud = _cloud, listener = _listener;
    if (cloud == null) return Future.value();
    final requested = _roomRequested;
    _roomRequested = false;
    _closing =
        releaseMediaResources([
          if (_isIOS) () => screenChannel.invokeMethod<void>('cancel'),
          cloud.stopLocalAudio,
          cloud.stopScreenCapture,
          cloud.stopLocalPreview,
          cloud.stopAllRemoteView,
          if (requested)
            () async {
              _exited = Completer<void>();
              cloud.exitRoom();
              await _exited!.future.timeout(
                const Duration(seconds: 5),
                onTimeout: () {},
              );
            },
          if (_isAndroid)
            () => mediaChannel.invokeMethod<void>('callSession', {
              'active': false,
            }),
          if (listener != null) () => cloud.unRegisterListener(listener),
        ]).whenComplete(() {
          _cloud = null;
          _listener = null;
          _closing = null;
        });
    return _closing!;
  }
}
