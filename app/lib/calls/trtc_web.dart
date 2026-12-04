import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_def.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_listener.dart';
import 'package:tencent_rtc_sdk/tx_device_manager.dart';

import '../core/api_error.dart';
import '../notifications/shell_push_channel.dart';

@JS('haloOpenTrtc')
external JSPromise<JSFunction> _openTrtc(JSFunction onEvent);

class TRTCCloud {
  TRTCCloud._();
  final _listeners = <TRTCCloudListener>{};
  late final JSFunction _call;
  late final _devices = _WebDevices(this);
  bool _hasRoute = false;

  static Future<TRTCCloud> sharedInstance() async {
    final cloud = TRTCCloud._();
    try {
      cloud._call = await _openTrtc(cloud._event.toJS).toDart;
    } catch (_) {
      throw const ApiError('音视频组件加载失败，请稍后重试');
    }
    return cloud;
  }

  void _send(String name, [Map<String, dynamic> args = const {}]) {
    _call.callAsFunction(null, name.toJS, jsonEncode(args).toJS);
  }

  void _event(JSString raw) {
    final event = jsonDecode(raw.toDart) as Map<String, dynamic>;
    final name = event['name'];
    final code = event['code'] as int? ?? 0;
    final userId = event['userId'] as String? ?? '';
    final available = event['available'] == true;
    for (final listener in _listeners.toList()) {
      switch (name) {
        case 'entered':
          listener.onEnterRoom?.call(code);
        case 'exited':
          listener.onExitRoom?.call(code);
        case 'error':
          listener.onError?.call(
            code,
            event['message'] as String? ?? '音视频操作失败',
          );
        case 'audio':
          listener.onUserAudioAvailable?.call(userId, available);
        case 'video':
          listener.onUserVideoAvailable?.call(userId, available);
        case 'screen':
          listener.onUserSubStreamAvailable?.call(userId, available);
        case 'userExit':
          listener.onRemoteUserLeaveRoom?.call(userId, code);
        case 'micReady':
          listener.onMicDidReady?.call();
        case 'screenStarted':
          listener.onScreenCaptureStarted?.call();
        case 'screenStopped':
          listener.onScreenCaptureStopped?.call(code);
        case 'screenFailed':
          listener.onScreenCaptureStopped?.call(-1);
        case 'connectionLost':
          listener.onConnectionLost?.call();
        case 'connectionRecovery':
          listener.onConnectionRecovery?.call();
      }
    }
  }

  void enterRoom(TRTCParams params, TRTCAppScene scene) => _send('enter', {
    'sdkAppId': params.sdkAppId,
    'userId': params.userId,
    'userSig': params.userSig,
    'roomId': params.roomId,
    'live': scene == TRTCAppScene.live || scene == TRTCAppScene.voiceChatRoom,
    'audience': params.role == TRTCRoleType.audience,
  });
  void exitRoom() {
    if (_hasRoute) _speaker(null);
    _send('exit');
  }

  void _speaker(bool? speaker) {
    final shell = shellPushChannel();
    if (shell == null) return;
    _hasRoute = speaker != null;
    unawaited(
      shell
          .invokeMethod<void>('shellSpeaker', speaker)
          .catchError((Object _) {}),
    );
  }

  void registerListener(TRTCCloudListener listener) => _listeners.add(listener);
  void unRegisterListener(TRTCCloudListener listener) =>
      _listeners.remove(listener);
  TXDeviceManager getDeviceManager() => _devices;
  void setAudioCaptureVolume(int volume) {}
  void setAudioPlayoutVolume(int volume) =>
      _send('outputVolume', {'value': volume});
  void muteAllRemoteAudio(bool muted) => setAudioPlayoutVolume(muted ? 0 : 100);
  void muteLocalAudio(bool muted) => _send('muteAudio', {'muted': muted});
  void muteLocalVideo(TRTCVideoStreamType stream, bool muted) =>
      _send('muteVideo', {'muted': muted});
  void setRemoteRenderParams(
    String userId,
    TRTCVideoStreamType stream,
    TRTCRenderParams params,
  ) {}
  void startLocalAudio(TRTCAudioQuality quality) => _send('startAudio');
  void stopLocalAudio() => _send('stopAudio');
  void startLocalPreview(bool frontCamera, int? viewId) =>
      _send('startVideo', {'front': frontCamera, 'id': viewId});
  void stopLocalPreview() => _send('stopVideo');
  void startRemoteView(
    String userId,
    TRTCVideoStreamType stream,
    int? viewId,
  ) => _send('startRemote', {
    'userId': userId,
    'sub': stream == TRTCVideoStreamType.sub,
    'id': viewId,
  });
  void stopRemoteView(String userId, TRTCVideoStreamType stream) => _send(
    'stopRemote',
    {'userId': userId, 'sub': stream == TRTCVideoStreamType.sub},
  );
  // Browser remote views are released together by exitRoom.
  void stopAllRemoteView() {}
  void startScreenCapture(
    int? viewId,
    TRTCVideoStreamType stream,
    TRTCVideoEncParam params,
  ) => _send('startScreen', {'id': viewId});
  void stopScreenCapture() => _send('stopScreen');
}

class _WebDevices implements TXDeviceManager {
  const _WebDevices(this.cloud);
  final TRTCCloud cloud;

  @override
  int switchCamera(bool frontCamera) {
    cloud._send('switchCamera', {'front': frontCamera});
    return 0;
  }

  @override
  int setAudioRoute(TXAudioRoute route) {
    cloud._speaker(route == TXAudioRoute.speakerPhone);
    return 0;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

extension type _VideoElement(JSObject _) implements JSObject {
  external void setAttribute(JSString name, JSString value);
}

class TRTCCloudVideoView extends StatelessWidget {
  const TRTCCloudVideoView({super.key, required this.onViewCreated});

  final ValueChanged<int> onViewCreated;
  static int _nextViewId = 0;

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'div',
    onElementCreated: (element) {
      final id = ++_nextViewId;
      final view = _VideoElement(element as JSObject);
      view.setAttribute('id'.toJS, 'halo-trtc-$id'.toJS);
      view.setAttribute(
        'style'.toJS,
        'width:100%;height:100%;overflow:hidden'.toJS,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) onViewCreated(id);
      });
    },
  );
}
