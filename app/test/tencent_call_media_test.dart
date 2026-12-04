import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/tencent_call_media.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:tencent_rtc_sdk/trtc_cloud.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_def.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_listener.dart';
import 'package:tencent_rtc_sdk/tx_device_manager.dart';

class FakeCloud implements TRTCCloud {
  TRTCCloudListener? listener;
  final local = <int?>[], remote = <String>[];
  final remoteTypes = <TRTCVideoStreamType>[];
  final captures = <String?>[];
  final inApp = <TRTCVideoStreamType>[];
  int captureStops = 0;
  int audioStarts = 0;
  final audioMutes = <bool>[];
  int roomEntries = 0;
  final videoMuted = <bool>[];
  final releases = <String>[];
  final releaseFailures = <String>{};
  final device = _FakeDevice();

  void release(String stage) {
    releases.add(stage);
    if (releaseFailures.contains(stage)) throw StateError(stage);
  }

  @override
  void muteLocalVideo(TRTCVideoStreamType streamType, bool mute) {
    videoMuted.add(mute);
  }

  @override
  void stopLocalAudio() => release('audio');

  @override
  void startLocalAudio(TRTCAudioQuality quality) {
    audioStarts++;
  }

  @override
  void muteLocalAudio(bool mute) {
    audioMutes.add(mute);
  }
  @override
  void stopLocalPreview() => release('preview');
  @override
  void stopAllRemoteView() => release('remote');
  @override
  void registerListener(TRTCCloudListener value) {
    listener = value;
  }

  @override
  void unRegisterListener(TRTCCloudListener value) {
    if (identical(listener, value)) listener = null;
    release('listener');
  }

  @override
  void enterRoom(TRTCParams params, TRTCAppScene scene) {
    roomEntries++;
    scheduleMicrotask(() => listener?.onEnterRoom?.call(1));
  }

  @override
  void exitRoom() {
    release('room');
    listener?.onExitRoom?.call(0);
  }

  @override
  void startLocalPreview(bool frontCamera, int? viewId) {
    local.add(viewId);
  }

  @override
  void startRemoteView(
    String userId,
    TRTCVideoStreamType streamType,
    int? viewId,
  ) {
    remote.add('$userId:$viewId');
    remoteTypes.add(streamType);
  }

  @override
  void startScreenCapture(
    int? viewId,
    TRTCVideoStreamType streamType,
    TRTCVideoEncParam params,
  ) {
    inApp.add(streamType);
  }

  @override
  void startScreenCaptureByReplaykit(
    TRTCVideoStreamType type,
    TRTCVideoEncParam params,
    String? appGroup,
  ) {
    captures.add(appGroup);
  }

  @override
  void stopScreenCapture() {
    captureStops++;
    release('screen');
  }

  @override
  TXDeviceManager getDeviceManager() => device;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeDevice implements TXDeviceManager {
  @override
  bool isFrontCamera() => true;
  @override
  int switchCamera(bool frontCamera) => 0;
  @override
  double getCameraZoomMaxRatio() => 1;
  @override
  int setCameraZoomRatio(double ratio) => 0;
  @override
  bool isAutoFocusEnabled() => false;
  @override
  int enableCameraAutoFocus(bool enabled) => 0;
  @override
  int setCameraFocusPosition(double x, double y) => 0;
  @override
  int enableCameraTorch(bool enabled) => 0;
  @override
  final audioRoutes = <TXAudioRoute>[];
  int setAudioRoute(TXAudioRoute route) {
    audioRoutes.add(route);
    return 0;
  }
  @override
  List<TXDeviceInfo> getDevicesList(TXMediaDeviceType type) => [];
  @override
  int setCurrentDevice(TXMediaDeviceType type, String deviceId) => 0;
  @override
  TXDeviceInfo getCurrentDevice(TXMediaDeviceType type) => TXDeviceInfo();
  @override
  int setCurrentDeviceVolume(TXMediaDeviceType type, int volume) => 0;
  @override
  int getCurrentDeviceVolume(TXMediaDeviceType type) => 0;
  @override
  int setCurrentDeviceMute(TXMediaDeviceType type, bool mute) => 0;
  @override
  bool getCurrentDeviceMute(TXMediaDeviceType type) => false;
  @override
  int enableFollowingDefaultAudioDevice(TXMediaDeviceType type, bool enable) =>
      0;
  @override
  int startCameraDeviceTest(int viewId) => 0;
  @override
  void stopCameraDeviceTest() {}
  @override
  int startMicDeviceTest(int interval) => 0;
  @override
  int startMicDeviceTestAndPlayback(int interval, bool playback) => 0;
  @override
  void stopMicDeviceTest() {}
  @override
  int startSpeakerDeviceTest(String filePath) => 0;
  @override
  void stopSpeakerDeviceTest() {}
  @override
  int setApplicationPlayVolume(int volume) => 0;
  @override
  int getApplicationPlayVolume() => 0;
  @override
  int setApplicationMuteState(bool mute) => 0;
  @override
  int getApplicationMuteState() => 0;
  @override
  void setCameraCaptureParam(TXCameraCaptureParam params) {}
  @override
  int setDeviceObserver(TXDeviceObserver? observer) => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const screenChannel = MethodChannel('test/linkx-screen');
  const mediaChannel = MethodChannel('test/linkx-media');
  const credentials = {
    'sdkAppID': 1,
    'roomID': 2,
    'userID': 'self',
    'userSig': 'fixture',
  };
  late FakeCloud cloud;
  late TencentCallMedia media;
  setUp(() {
    cloud = FakeCloud();
    media = TencentCallMedia(createCloud: () async => cloud);
  });
  tearDown(() async {
    await media.disconnect();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(mediaChannel, null);
    messenger.setMockMethodCallHandler(screenChannel, null);
  });

  Future<void> androidAudioCall(Completer<void> cameraReady) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, (call) async {
          if (call.arguments['active'] == true &&
              call.arguments['video'] == true) {
            await cameraReady.future;
          }
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isAndroid: true,
      mediaChannel: mediaChannel,
    );
    await media.connect(credentials, video: false);
    media.bindLocal(10);
  }

  test('Android join waits for foreground service confirmation', () async {
    final ready = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, (call) async {
          if (call.arguments['active'] == true) await ready.future;
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isAndroid: true,
      mediaChannel: mediaChannel,
    );
    media.bindLocal(10);
    final connect = media.connect(credentials, video: true);
    await Future<void>.delayed(Duration.zero);
    expect(cloud.roomEntries, 0);
    expect(cloud.local, isEmpty);
    ready.complete();
    await connect;
    expect(cloud.roomEntries, 1);
    expect(cloud.local, [10]);
  });

  test(
    'Android camera and newly attached view wait for foreground service',
    () async {
      final ready = Completer<void>();
      await androidAudioCall(ready);
      media.camera(true);
      await Future<void>.delayed(Duration.zero);
      media.bindLocal(11);
      expect(cloud.local, isEmpty);
      expect(cloud.videoMuted, isEmpty);
      ready.complete();
      await Future<void>.delayed(Duration.zero);
      expect(cloud.local, [11]);
      expect(cloud.videoMuted, [false]);
    },
  );

  test('Android rejected foreground service never opens camera', () async {
    final ready = Completer<void>();
    await androidAudioCall(ready);
    final error = media.events.firstWhere((event) => event.type == 'error');
    media.camera(true);
    await Future<void>.delayed(Duration.zero);
    ready.completeError(PlatformException(code: 'call_session_failed'));
    expect((await error).message, contains('摄像头未开启'));
    media.bindLocal(11);
    expect(cloud.local, isEmpty);
    expect(cloud.videoMuted, isEmpty);
  });

  test('Android camera off invalidates a pending service approval', () async {
    final ready = Completer<void>();
    await androidAudioCall(ready);
    media.camera(true);
    await Future<void>.delayed(Duration.zero);
    media.camera(false);
    ready.complete();
    await Future<void>.delayed(Duration.zero);
    media.bindLocal(11);
    expect(cloud.local, isEmpty);
    expect(cloud.videoMuted, [true]);
  });

  test('Android hangup invalidates a pending camera approval', () async {
    final ready = Completer<void>();
    await androidAudioCall(ready);
    media.camera(true);
    await Future<void>.delayed(Duration.zero);
    await media.disconnect();
    ready.complete();
    await Future<void>.delayed(Duration.zero);
    expect(cloud.local, isEmpty);
    expect(cloud.videoMuted, isEmpty);
  });

  test('cleanup attempts room, native service and listener after earlier SDK failures', () async {
    var stoppedNative = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, (call) async {
          if (call.arguments['active'] == false) stoppedNative = true;
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isAndroid: true,
      mediaChannel: mediaChannel,
    );
    await media.connect(credentials, video: false);
    cloud.releaseFailures.addAll(['audio', 'screen']);
    await expectLater(media.disconnect(), throwsA(isA<StateError>()));
    expect(cloud.releases, [
      'audio',
      'screen',
      'preview',
      'remote',
      'room',
      'listener',
    ]);
    expect(stoppedNative, true);
    expect(cloud.listener, isNull);
    await media.disconnect();
  });

  test(
    'failure from cancelled Android join does not disconnect replacement call',
    () async {
      final ready = Completer<void>();
      var requestCount = 0;
      var stoppedNative = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaChannel, (call) async {
            if (call.arguments['active'] == true && ++requestCount == 1) {
              await ready.future;
            }
            if (call.arguments['active'] == false) stoppedNative++;
            return null;
          });
      media = TencentCallMedia(
        createCloud: () async => cloud,
        isAndroid: true,
        mediaChannel: mediaChannel,
      );
      final oldJoin = expectLater(
        media.connect(credentials, video: false),
        throwsA(isA<Exception>()),
      );
      await Future<void>.delayed(Duration.zero);
      await media.disconnect();
      await media.connect(credentials, video: false);
      final previousStops = stoppedNative;
      ready.completeError(PlatformException(code: 'cancelled'));
      await oldJoin;
      expect(stoppedNative, previousStops);
      expect(cloud.listener, isNotNull);
    },
  );

  test('local view before enter binds once; duplicate callbacks do not restart camera', () async {
    media.bindLocal(10);
    await media.connect(credentials, video: true);
    media.bindLocal(10);
    expect(cloud.local, [10]);
  });
  test(
    'legacy iOS screen publisher main track binds independently of camera',
    () async {
      await media.connect(credentials, video: true);
      cloud.listener!.onUserVideoAvailable!('screen_peer', true);
      media.bindScreen('screen_peer', 50);
      media.bindScreen('screen_peer', 50);
      expect(cloud.remote, ['screen_peer:50']);
    },
  );
  test('substream created before view attaches exactly once', () async {
    await media.connect(credentials, video: true);
    cloud.listener!.onUserSubStreamAvailable!('peer', true);
    media.bindScreen('peer', 50);
    media.bindScreen('peer', 50);
    expect(cloud.remote, ['peer:50']);
  });
  test(
    'legacy screen_ user substream is not mistaken for main camera',
    () async {
      await media.connect(credentials, video: true);
      cloud.listener!.onUserSubStreamAvailable!('screen_peer', true);
      media.bindScreen('screen_peer', 51);
      expect(cloud.remoteTypes, [TRTCVideoStreamType.sub]);
    },
  );
  test(
    'screen publisher switching from main to sub rebinds correct track',
    () async {
      await media.connect(credentials, video: true);
      media.bindScreen('screen_peer', 51);
      cloud.listener!.onUserVideoAvailable!('screen_peer', true);
      cloud.listener!.onUserSubStreamAvailable!('screen_peer', true);
      expect(cloud.remoteTypes, [
        TRTCVideoStreamType.big,
        TRTCVideoStreamType.sub,
      ]);
    },
  );
  test(
    'camera-off callback cannot remove an active screen_ substream',
    () async {
      await media.connect(credentials, video: true);
      cloud.listener!.onUserSubStreamAvailable!('screen_peer', true);
      cloud.listener!.onUserVideoAvailable!('screen_peer', false);
      media.bindScreen('screen_peer', 51);
      expect(cloud.remoteTypes, [TRTCVideoStreamType.sub]);
    },
  );
  test('iOS screen share publishes from the screen_ user without touching the meeting camera', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screenChannel, (call) async {
          calls.add(call);
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isIOS: true,
      screenChannel: screenChannel,
    );
    media.bindLocal(10);
    await media.connect({
      ...credentials,
      'tencent_screen_credentials': {
        'sdkAppID': 1,
        'roomID': 2,
        'userID': 'screen_abc',
        'userSig': 'sig',
      },
    }, video: true);
    await media.startScreenShare();
    expect(calls.single.method, 'publish');
    final args = calls.single.arguments as Map;
    expect(args['userID'], 'screen_abc');
    expect(args['roomID'], 2);
    expect(cloud.captures, isEmpty);
    expect(cloud.local, [10]);
    await media.stopScreenShare();
    expect(calls.last.method, 'cancel');
    expect(cloud.captureStops, 0);
    expect(cloud.local, [10]);
  });
  test('iOS screen share without a screen_ user does not open the picker', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screenChannel, (call) async {
          calls.add(call.method);
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isIOS: true,
      screenChannel: screenChannel,
    );
    await media.connect(credentials, video: false);
    await expectLater(
      media.startScreenShare(),
      throwsA(isA<ApiError>()),
    );
    expect(calls, ['cancel']);
    expect(cloud.captures, isEmpty);
  });
  test('stop while iOS screen publish is pending rejects start', () async {
    final calls = <String>[];
    final gate = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screenChannel, (call) async {
          calls.add(call.method);
          if (call.method == 'publish') await gate.future;
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isIOS: true,
      screenChannel: screenChannel,
    );
    await media.connect({
      ...credentials,
      'tencent_screen_credentials': {
        'sdkAppID': 1,
        'roomID': 2,
        'userID': 'screen_abc',
        'userSig': 'sig',
      },
    }, video: false);
    final sharing = media.startScreenShare();
    final rejected = expectLater(sharing, throwsA(isA<Exception>()));
    await Future<void>.delayed(Duration.zero);
    await media.stopScreenShare();
    gate.complete();
    await rejected;
    expect(calls, contains('cancel'));
    expect(cloud.captureStops, 0);
  });
  test('remote track before view binds when native view arrives', () async {
    await media.connect(credentials, video: true);
    cloud.listener!.onUserVideoAvailable!('peer', true);
    expect(cloud.remote, isEmpty);
    media.bindRemote('peer', 20);
    media.bindRemote('peer', 20);
    cloud.listener!.onUserVideoAvailable!('peer', true);
    expect(cloud.remote, ['peer:20']);
  });
  test(
    'view before remote track and recreated view both bind correctly',
    () async {
      media.bindRemote('peer', 20);
      await media.connect(credentials, video: true);
      cloud.listener!.onUserVideoAvailable!('peer', true);
      media.bindRemote('peer', 21);
      expect(cloud.remote, ['peer:20', 'peer:21']);
    },
  );
  test('camera off/on track restarts only the affected remote track', () async {
    media.bindRemote('peer', 20);
    await media.connect(credentials, video: true);
    cloud.listener!.onUserVideoAvailable!('peer', true);
    cloud.listener!.onUserVideoAvailable!('peer', false);
    cloud.listener!.onUserVideoAvailable!('peer', true);
    expect(cloud.remote, ['peer:20', 'peer:20']);
  });
  test('new call never binds destroyed views from previous call', () async {
    media.bindLocal(10);
    media.bindRemote('peer', 20);
    await media.connect(credentials, video: true);
    await media.disconnect();
    media.clearViews();
    await media.connect(credentials, video: true);
    cloud.listener!.onUserVideoAvailable!('peer', true);
    expect(cloud.local, [10]);
    expect(cloud.remote, isEmpty);
    media.bindLocal(30);
    media.bindRemote('peer', 40);
    expect(cloud.local, [10, 30]);
    expect(cloud.remote, ['peer:40']);
  });

  test('Android reapplies the speaker after the mic opens', () async {
    final routes = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, (call) async {
          if (call.method == 'speakerRoute') {
            routes.add(call.arguments['speaker'] == true);
          }
          return null;
        });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isAndroid: true,
      mediaChannel: mediaChannel,
    );
    await media.connect({
      ...credentials,
      'linkx_meeting_mic': true,
    }, video: false);
    await Future<void>.delayed(Duration.zero);
    expect(routes, [true]);
    expect(cloud.device.audioRoutes, [TXAudioRoute.speakerPhone]);
    media.speaker(false);
    await Future<void>.delayed(Duration.zero);
    expect(routes, [true, false]);
    expect(cloud.device.audioRoutes, [
      TXAudioRoute.speakerPhone,
      TXAudioRoute.earpiece,
    ]);
    cloud.listener!.onMicDidReady!.call();
    await Future<void>.delayed(Duration.zero);
    expect(routes.last, false);
    expect(cloud.device.audioRoutes.last, TXAudioRoute.earpiece);
  });

  test('a call still mutes immediately', () async {
    await media.connect(credentials, video: false);
    media.mute(true);
    expect(cloud.audioStarts, 1);
    expect(cloud.audioMutes, [true]);
  });

  test('a meeting waits for the mic, then reopens it once if capture failed', () async {
    const callkit = MethodChannel('test/linkx-callkit');
    var prepared = 0;
    final screenCalls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(screenChannel, (call) async {
      screenCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(callkit, (call) async {
      if (call.method == 'prepareCapture') prepared++;
      return null;
    });
    media = TencentCallMedia(
      createCloud: () async => cloud,
      isIOS: true,
      screenChannel: screenChannel,
      captureChannel: callkit,
    );
    await media.connect({
      ...credentials,
      'linkx_meeting_mic': true,
    }, video: false);
    expect(screenCalls, ['cancel']);
    expect(prepared, 0);
    expect(cloud.audioStarts, 0);
    expect(cloud.audioMutes, isEmpty);
    media.mute(false);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(prepared, 1);
    expect(cloud.audioStarts, 1);
    cloud.listener!.onMicDidReady!.call();
    expect(cloud.audioMutes, [false]);
    media.mute(true);
    expect(cloud.releases.where((stage) => stage == 'audio'), isNotEmpty);
    expect(cloud.audioStarts, 1);
    media.mute(false);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(cloud.audioStarts, 2);
    cloud.listener!.onMicDidReady!.call();
    expect(cloud.audioMutes.last, false);

    cloud.listener!.onError!.call(-1302, 'mic');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(cloud.audioStarts, 3);
    cloud.listener!.onMicDidReady!.call();
    expect(cloud.audioMutes.last, false);
    messenger.setMockMethodCallHandler(callkit, null);
  });
}
