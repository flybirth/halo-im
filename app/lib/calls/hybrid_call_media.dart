import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' as lk;
// livekit_client 2.12.0 exposes this documented controller only through src.
// Keep the pinned SDK version: auto-publication must remain disabled until
// our backend permission/meeting-generation checks have completed.
// ignore: implementation_imports
import 'package:livekit_client/src/managers/broadcast_manager.dart'
    show BroadcastManager;

import '../core/api_error.dart';
import '../core/business_api.dart';
import '../core/media_audio_coordinator.dart';
import '../notifications/shell_push_channel.dart';
import 'call_controller.dart';
import 'media_policy.dart';
import 'shell_screen_share.dart';
import 'tencent_call_media.dart';

/// Uses only credentials returned by the unchanged business API. This is the
/// existing self-hosted fallback, not a new LiveKit Cloud account/provider.
class HybridCallMedia extends ChangeNotifier
    implements CallMedia, ScreenShareMedia {
  HybridCallMedia({
    this.allowMeetingLivekit = false,
    MediaAudioCoordinator? audioCoordinator,
    TencentCallMedia? tencentMedia,
    this.mediaCleanupTimeout = const Duration(seconds: 10),
  }) : _audio = audioCoordinator ?? MediaAudioCoordinator.instance,
       tencent = tencentMedia ?? TencentCallMedia() {
    _tencentEvents = tencent.events.listen((event) {
      if (provider == 'tencent') _events.add(event);
    });
  }
  final bool allowMeetingLivekit;
  final Duration mediaCleanupTimeout;
  final MediaAudioCoordinator _audio;
  MediaAudioLease? _audioLease;
  Future<MediaAudioLease>? _audioAcquisition;
  final TencentCallMedia tencent;
  final _shellScreenShare = ShellScreenShare();
  final _events = StreamController<CallMediaEvent>.broadcast();
  late final StreamSubscription<CallMediaEvent> _tencentEvents;
  @override
  Stream<CallMediaEvent> get events => _events.stream;
  String provider = 'tencent';
  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _listener;
  final _videos = <String>{}, _screens = <String>{}, _mics = <String>{};
  int _epoch = 0;
  int _cameraGeneration = 0;
  bool _front = true, _disposed = false;
  bool _screenStarting = false, _sharing = false;
  int _screenGeneration = 0;
  Completer<void>? _broadcastStarted;
  Future<void>? _closing;
  Future<void>? _pendingConnection;
  Future<void> _commands = Future.value();
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> connect(Json credentials, {required bool video}) async {
    final desired =
        '${credentials['mediaProvider'] ?? credentials['media_provider'] ?? 'tencent'}';
    if (desired != 'tencent' &&
        !(desired == 'cn2' && approvedCn2(credentials)) &&
        !(desired == 'livekit' && allowMeetingLivekit)) {
      throw const ApiError('后台没有批准该媒体线路');
    }
    final url =
        '${credentials['serverURL'] ?? credentials['server_url'] ?? ''}';
    final token = '${credentials['token'] ?? credentials['callerToken'] ?? ''}';
    if (desired != 'tencent' && (!validMediaServer(url) || token.isEmpty)) {
      throw const ApiError('媒体凭据不完整或地址不安全');
    }
    await disconnect();
    if (_disposed) throw const ApiError('媒体会话已关闭');
    final epoch = ++_epoch;
    provider = desired;
    _notify();
    // Await local live-player teardown before TRTC/LiveKit takes over audio.
    // Merely notifying the watch page starts an asynchronous pause and can
    // otherwise let its late cleanup deactivate a newly connected call.
    final audioAcquisition = _audio.acquireCall(
      useLiveKit: desired != 'tencent',
      isCurrent: () => epoch == _epoch && !_disposed,
    );
    _audioAcquisition = audioAcquisition;
    late final MediaAudioLease audioLease;
    try {
      audioLease = await audioAcquisition;
    } finally {
      if (identical(_audioAcquisition, audioAcquisition)) {
        _audioAcquisition = null;
      }
    }
    if (epoch != _epoch || _disposed) {
      await audioLease.release();
      throw const ApiError('通话已取消');
    }
    _audioLease = audioLease;
    if (desired == 'tencent') {
      try {
        await _joinSafely(
          () => tencent.connect(credentials, video: video),
          tencent.disconnect,
          epoch,
        );
      } catch (_) {
        if (epoch == _epoch) await disconnect();
        rethrow;
      }
      return;
    }
    final room = lk.Room(
      roomOptions: const lk.RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultScreenShareCaptureOptions: lk.ScreenShareCaptureOptions(
          useiOSBroadcastExtension: true,
          maxFrameRate: 10,
        ),
      ),
    );
    // Backend ownership and current session must be rechecked after consent.
    // Do not let an old system sheet auto-publish into a new meeting.
    if (!kIsWeb && Platform.isIOS) {
      BroadcastManager().shouldPublishTrack = false;
    }
    _room = room;
    _listener = room.createListener()
      ..on<lk.RoomEvent>((event) {
        if (epoch != _epoch) return;
        if (event is lk.RoomReconnectingEvent) {
          _events.add(const CallMediaEvent('reconnecting'));
        }
        if (event is lk.RoomReconnectedEvent) {
          _events.add(const CallMediaEvent('reconnected'));
        }
        if (event is lk.RoomDisconnectedEvent) {
          _events.add(const CallMediaEvent('error', message: '媒体连接已断开，请重试'));
        }
        _sync();
      });
    try {
      await _joinSafely(
        () async {
          final meetingMic = credentials['linkx_meeting_mic'] == true;
          if (!kIsWeb && Platform.isAndroid) {
            await const MethodChannel('linkx/media')
                .invokeMethod<void>('callSession', {
                  'active': true,
                  'video': video,
                  if (meetingMic) 'captureMic': false,
                })
                .timeout(const Duration(seconds: 10));
          }
          if (epoch != _epoch) throw const ApiError('通话已取消');
          await room.connect(url, token);
          if (epoch != _epoch) throw const ApiError('通话已取消');
          // Meetings stay silent until the user opens the microphone.
          await room.localParticipant?.setMicrophoneEnabled(!meetingMic);
          if (epoch != _epoch) throw const ApiError('通话已取消');
          await room.localParticipant?.setCameraEnabled(video);
          if (epoch != _epoch) throw const ApiError('通话已取消');
          _sync();
        },
        room.disconnect,
        epoch,
      );
    } catch (_) {
      // disconnect may have run during an in-flight SDK connect/publish. Always
      // close this specific room again; never close a replacement session.
      if (epoch == _epoch) {
        await disconnect();
      }
      rethrow;
    }
  }

  Future<void> _joinSafely(
    Future<void> Function() join,
    Future<void> Function() leave,
    int epoch,
  ) {
    final pending = () async {
      try {
        await join();
        if (epoch != _epoch || _disposed) throw const ApiError('通话已取消');
      } catch (_) {
        // A cancelled native join may finish after disconnect. Keep this last
        // leave inside the tracked future so audio cannot be reclaimed first.
        if (epoch != _epoch || _disposed) await leave();
        rethrow;
      }
    }();
    _pendingConnection = pending;
    return pending.whenComplete(() {
      if (identical(_pendingConnection, pending)) _pendingConnection = null;
    });
  }

  lk.VideoTrack? track({String userId = '', bool screen = false}) {
    final Iterable<lk.TrackPublication> publications = userId.isEmpty
        ? (_room?.localParticipant?.videoTrackPublications ?? [])
        : (_room?.remoteParticipants[userId]?.videoTrackPublications ?? []);
    for (final publication in publications) {
      if (publication.source ==
              (screen
                  ? lk.TrackSource.screenShareVideo
                  : lk.TrackSource.camera) &&
          !publication.muted &&
          publication.track is lk.VideoTrack) {
        return publication.track as lk.VideoTrack;
      }
    }
    return null;
  }

  bool _remoteMicOpen(String userId) {
    final publications =
        _room?.remoteParticipants[userId]?.audioTrackPublications;
    if (publications == null) return false;
    for (final publication in publications) {
      if (publication.source == lk.TrackSource.microphone &&
          !publication.muted) {
        return true;
      }
    }
    return false;
  }

  void _sync() {
    if (_sharing && track(screen: true) == null) {
      _sharing = false;
      _events.add(const CallMediaEvent('screen-stopped'));
      unawaited(_stopScreenPlatform().catchError((_) {}));
    }
    final ids = {...?_room?.remoteParticipants.keys, ..._videos, ..._screens};
    for (final id in ids) {
      for (final screen in [false, true]) {
        final set = screen ? _screens : _videos;
        final available = track(userId: id, screen: screen) != null;
        if (set.contains(id) == available) continue;
        if (available) {
          set.add(id);
        } else {
          set.remove(id);
        }
        _events.add(
          CallMediaEvent(
            screen ? 'screen' : 'video',
            userId: id,
            available: available,
          ),
        );
      }
    }
    final audioIds = {...?_room?.remoteParticipants.keys, ..._mics};
    for (final id in audioIds) {
      if (id.startsWith('screen_')) {
        if (_mics.remove(id)) {
          _events.add(CallMediaEvent('audio', userId: id, available: false));
        }
        continue;
      }
      final available = _remoteMicOpen(id);
      if (_mics.contains(id) == available) continue;
      if (available) {
        _mics.add(id);
      } else {
        _mics.remove(id);
      }
      _events.add(CallMediaEvent('audio', userId: id, available: available));
    }
    _notify();
  }

  void _command(Future<void> Function(lk.Room room) action) {
    final room = _room, epoch = _epoch;
    if (room == null) return;
    _commands = _commands.then((_) async {
      if (epoch != _epoch) return;
      try {
        await action(room);
        if (epoch == _epoch) _sync();
      } catch (_) {
        if (epoch == _epoch) {
          _events.add(const CallMediaEvent('error', message: '音视频控制失败，请重试'));
        }
      }
    });
  }

  @override
  void clearViews() => tencent.clearViews();
  @override
  void bindLocal(int viewId) => tencent.bindLocal(viewId);
  @override
  void bindRemote(String userId, int viewId) =>
      tencent.bindRemote(userId, viewId);
  void bindScreen(String userId, int viewId) =>
      tencent.bindScreen(userId, viewId);
  @override
  void mute(bool value) {
    if (provider == 'tencent') {
      tencent.mute(value);
      return;
    }
    _command((room) async {
      await room.localParticipant?.setMicrophoneEnabled(!value);
    });
  }

  @override
  void speaker(bool value) {
    if (provider == 'tencent') {
      tencent.speaker(value);
      return;
    }
    _command((_) async {
      if (kIsWeb) {
        await shellPushChannel()?.invokeMethod<void>('shellSpeaker', value);
      } else {
        await lk.AudioManager.instance.setSpeakerOutputPreferred(value);
      }
    });
  }

  @override
  void camera(bool value) {
    if (provider == 'tencent') {
      tencent.camera(value);
      return;
    }
    final epoch = _epoch;
    final generation = ++_cameraGeneration;
    _command((room) async {
      if (generation != _cameraGeneration) return;
      if (value && (!kIsWeb && Platform.isAndroid)) {
        await const MethodChannel('linkx/media')
            .invokeMethod<void>('callSession', {'active': true, 'video': true})
            .timeout(const Duration(seconds: 10));
      }
      if (epoch != _epoch || generation != _cameraGeneration) return;
      await room.localParticipant?.setCameraEnabled(value);
    });
  }

  @override
  void switchCamera() {
    if (provider == 'tencent') {
      tencent.switchCamera();
      return;
    }
    _front = !_front;
    _command((_) async {
      final video = track();
      if (video is lk.LocalVideoTrack) {
        await video.setCameraPosition(
          _front ? lk.CameraPosition.front : lk.CameraPosition.back,
        );
      }
    });
  }

  @override
  Future<void> startScreenShare() async {
    if (provider == 'tencent') {
      await tencent.startScreenShare();
      return;
    }
    final room = _room, epoch = _epoch;
    if (room?.localParticipant == null) throw const ApiError('媒体连接尚未建立');
    if (_screenStarting || _sharing) throw const ApiError('屏幕共享正在启动');
    _screenStarting = true;
    final generation = ++_screenGeneration;
    void checkCurrent() {
      if (epoch != _epoch || generation != _screenGeneration || _disposed) {
        throw const ApiError('屏幕共享已取消');
      }
    }

    try {
      if (kIsWeb && shellPushChannel() != null) {
        await _shellScreenShare.start(room!.localParticipant!, () {
          if (generation != _screenGeneration || epoch != _epoch) return;
          ++_screenGeneration;
          _sharing = false;
          unawaited(_shellScreenShare.stop().catchError((Object _) {}));
          _events.add(const CallMediaEvent('screen-stopped'));
        });
        checkCurrent();
        _sharing = true;
        _sync();
        return;
      }
      if (!kIsWeb && Platform.isIOS) {
        await const MethodChannel('linkx/screen-share')
            .invokeMethod<void>('prepare', {'provider': 'livekit'});
        checkCurrent();
        final started = Completer<void>();
        _broadcastStarted = started;
        unawaited(started.future.catchError((_) {}));
        final manager = BroadcastManager();
        void onBroadcast() {
          if (manager.isBroadcasting && !started.isCompleted) {
            started.complete();
          }
        }

        manager.addListener(onBroadcast);
        try {
          await const MethodChannel('linkx/screen-share')
              .invokeMethod<void>('present');
          await started.future.timeout(const Duration(seconds: 45));
        } finally {
          manager.removeListener(onBroadcast);
          if (identical(_broadcastStarted, started)) _broadcastStarted = null;
        }
      } else if (!kIsWeb && Platform.isAndroid) {
        if (!await rtc.Helper.requestCapturePermission()) {
          throw const ApiError('未允许屏幕共享');
        }
        checkCurrent();
        await const MethodChannel('linkx/media')
            .invokeMethod<void>('screenSession', {'active': true})
            .timeout(const Duration(seconds: 10));
      } else if (!kIsWeb) {
        throw const ApiError('此平台不支持原生屏幕共享');
      }
      checkCurrent();
      if ((!kIsWeb && Platform.isIOS) && !BroadcastManager().isBroadcasting) {
        throw const ApiError('系统已停止屏幕共享，请重新申请');
      }
      final publication = await room!.localParticipant!.setScreenShareEnabled(
        true,
        screenShareCaptureOptions: const lk.ScreenShareCaptureOptions(
          useiOSBroadcastExtension: true,
          maxFrameRate: 10,
        ),
      );
      checkCurrent();
      if (publication == null || publication.track == null) {
        throw const ApiError('屏幕共享未启动，请重新授权');
      }
      _sharing = true;
      _sync();
    } catch (_) {
      // This room, not a replacement room that may have joined meanwhile.
      try {
        await room?.localParticipant?.setScreenShareEnabled(false);
      } finally {
        if (epoch == _epoch) await _stopScreenPlatform();
      }
      rethrow;
    } finally {
      _screenStarting = false;
    }
  }

  @override
  Future<void> stopScreenShare() async {
    if (provider == 'tencent') {
      await tencent.stopScreenShare();
      return;
    }
    ++_screenGeneration;
    _sharing = false;
    if (_broadcastStarted != null && !_broadcastStarted!.isCompleted) {
      _broadcastStarted!.completeError(const ApiError('屏幕共享已取消'));
    }
    try {
      await _room?.localParticipant?.setScreenShareEnabled(false);
    } finally {
      await _stopScreenPlatform();
    }
  }

  Future<void> _stopScreenPlatform() async {
    if (kIsWeb) {
      await _shellScreenShare.stop();
    } else if (Platform.isIOS) {
      try {
        await const MethodChannel('linkx/screen-share')
            .invokeMethod<void>('cancel');
      } finally {
        await BroadcastManager().requestStop();
      }
    } else if (!kIsWeb && Platform.isAndroid) {
      await const MethodChannel('linkx/media')
          .invokeMethod<void>('screenSession', {'active': false});
    }
  }

  @override
  Future<void> disconnect() {
    if (_closing != null) return _closing!;
    ++_epoch;
    ++_cameraGeneration;
    ++_screenGeneration;
    _sharing = false;
    if (_broadcastStarted != null && !_broadcastStarted!.isCompleted) {
      _broadcastStarted!.completeError(const ApiError('会议已结束'));
    }
    final room = _room, listener = _listener;
    final audioLease = _audioLease, audioAcquisition = _audioAcquisition;
    final pendingConnection = _pendingConnection;
    _audioLease = null;
    _audioAcquisition = null;
    _room = null;
    _listener = null;
    _videos.clear();
    _screens.clear();
    _mics.clear();
    final nativeTasks = <Future<void>>[];
    Future<void> track(FutureOr<void> Function() phase) {
      final pending = Future<void>.sync(phase);
      // Preserve the actual native future, not its phase-timeout wrapper.
      nativeTasks.add(
        pending.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      return pending;
    }

    final draining = () async {
      Object? firstError;
      StackTrace? firstStack;
      try {
        await releaseMediaResources(
          [
            () async {
              await listener?.dispose();
            },
            tencent.disconnect,
            if (room != null) ...[
              () async {
                await room.localParticipant?.setScreenShareEnabled(false);
              },
              room.disconnect,
              () async {
                await room.dispose();
              },
              _stopScreenPlatform,
              if (kIsWeb)
                () async {
                  await shellPushChannel()?.invokeMethod<void>('shellSpeaker');
                },
              if (!kIsWeb && Platform.isAndroid)
                () =>
                    const MethodChannel('linkx/media')
                        .invokeMethod<void>('callSession', {'active': false}),
            ],
          ].map(
            (phase) =>
                () => track(phase),
          ),
          phaseTimeout: mediaCleanupTimeout,
        );
      } catch (error, stack) {
        firstError = error;
        firstStack = stack;
      }
      // A timeout is feedback, not proof that a native operation stopped.
      // Retain call ownership until late SDK cleanup and cancelled joins have
      // really settled, including _joinSafely's late leave.
      await Future.wait([
        ...nativeTasks,
        if (pendingConnection != null)
          pendingConnection.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {},
          ),
      ]);
      await audioLease?.release();
      MediaAudioLease? pendingLease;
      try {
        pendingLease = await audioAcquisition;
      } catch (_) {
        // A cancelled/failed acquisition already queues its cleanup.
      }
      await pendingLease?.release();
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStack!);
      }
    }();
    _closing = draining
        .timeout(
          mediaCleanupTimeout,
          onTimeout: () => throw const ApiError('上一场通话仍在结束，请稍后重试'),
        )
        .whenComplete(() {
          _closing = null;
          _notify();
        });
    return _closing!;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_tencentEvents.cancel());
    unawaited(disconnect().whenComplete(_events.close).catchError((_) {}));
    super.dispose();
  }
}
