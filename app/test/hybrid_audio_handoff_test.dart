import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/hybrid_call_media.dart';
import 'package:linkx_flutter/calls/tencent_call_media.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/media_audio_coordinator.dart';

class _NativeMedia extends TencentCallMedia {
  final trace = <String>[];
  Future<void> Function()? join, leave;
  var joined = false;

  @override
  Future<void> connect(Json credentials, {required bool video}) async {
    joined = true;
    trace.add('join');
    await join?.call();
  }

  @override
  Future<void> disconnect() async {
    if (!joined) return;
    trace.add('leave-start');
    await leave?.call();
    joined = false;
    trace.add('leave-finished');
  }
}

Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _NativeMedia native;
  late MediaAudioCoordinator audio;
  late HybridCallMedia media;

  setUp(() {
    native = _NativeMedia();
    audio = MediaAudioCoordinator(
      startPlayback: () async => native.trace.add('live-start'),
      stopPlayback: () async => native.trace.add('live-stop'),
      prepareCall: (_) async => native.trace.add('call-audio'),
    );
    media = HybridCallMedia(
      audioCoordinator: audio,
      tencentMedia: native,
      mediaCleanupTimeout: const Duration(milliseconds: 60),
    );
  });

  tearDown(() async {
    native.join = null;
    native.leave = null;
    await media.disconnect();
    media.dispose();
    await settle();
  });

  test('native call waits for live peer and audio to stop', () async {
    final live = await audio.acquirePlayback(isCurrent: () => true);
    final peerClosed = Completer<void>();
    audio.registerPlayback(Object(), () async {
      await peerClosed.future;
      native.trace.add('live-peer-closed');
      await live!.release();
    });
    final connecting = media.connect({
      'mediaProvider': 'tencent',
    }, video: false);
    await settle();
    expect(native.trace, ['live-start']);
    peerClosed.complete();
    await connecting;
    expect(native.trace, [
      'live-start',
      'live-peer-closed',
      'live-stop',
      'call-audio',
      'join',
    ]);
  });

  test('disconnect retains ownership until native completion', () async {
    await media.connect({'mediaProvider': 'tencent'}, video: false);
    final nativeClosed = Completer<void>();
    native.leave = () => nativeClosed.future;
    final closing = media.disconnect();
    await settle();
    expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
    nativeClosed.complete();
    await closing;
    final live = await audio.acquirePlayback(isCurrent: () => true);
    expect(
      native.trace.indexOf('leave-finished'),
      lessThan(native.trace.indexOf('live-start')),
    );
    await live!.release();
  });

  test(
    'cleanup timeout cannot release audio before late native close',
    () async {
      await media.connect({'mediaProvider': 'tencent'}, video: false);
      final nativeClosed = Completer<void>();
      native.leave = () => nativeClosed.future;
      await expectLater(media.disconnect(), throwsA(isA<ApiError>()));
      expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
      expect(native.trace, ['call-audio', 'join', 'leave-start']);
      nativeClosed.complete();
      await settle();
      final live = await audio.acquirePlayback(isCurrent: () => true);
      expect(live, isNotNull);
      expect(
        native.trace.indexOf('leave-finished'),
        lessThan(native.trace.indexOf('live-start')),
      );
      await live!.release();
    },
  );

  test(
    'cancelled late join finishes its leave before audio is reclaimed',
    () async {
      final lateJoin = Completer<void>();
      final finalLeave = Completer<void>();
      var leaves = 0;
      native.join = () async {
        await lateJoin.future;
        // Simulate an SDK that finishes connecting despite the earlier leave.
        native.joined = true;
      };
      native.leave = () async {
        if (++leaves == 2) await finalLeave.future;
      };
      final connecting = media.connect({
        'mediaProvider': 'tencent',
      }, video: false);
      final cancelled = expectLater(connecting, throwsA(isA<ApiError>()));
      await settle();
      expect(native.trace, ['call-audio', 'join']);
      await expectLater(media.disconnect(), throwsA(isA<ApiError>()));
      expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
      lateJoin.complete();
      await settle();
      expect(leaves, 2);
      expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
      finalLeave.complete();
      await cancelled;
      await settle();
      final live = await audio.acquirePlayback(isCurrent: () => true);
      expect(live, isNotNull);
      expect(
        native.trace.indexOf('leave-finished'),
        lessThan(native.trace.indexOf('live-start')),
      );
      await live!.release();
    },
  );

  test(
    'cancelling pending audio acquisition never starts native call',
    () async {
      final paused = Completer<void>();
      audio.registerPlayback(Object(), () => paused.future);
      final connecting = media.connect({
        'mediaProvider': 'tencent',
      }, video: false);
      final cancelled = expectLater(connecting, throwsA(isA<ApiError>()));
      await settle();
      final closing = media.disconnect();
      paused.complete();
      await cancelled;
      await closing;
      expect(native.trace, isEmpty);
      final live = await audio.acquirePlayback(isCurrent: () => true);
      await live!.release();
    },
  );
}
