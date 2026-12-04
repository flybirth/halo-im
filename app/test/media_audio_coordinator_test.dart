import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/media_audio_coordinator.dart';

Future<void> settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late List<String> events;
  late MediaAudioCoordinator audio;

  setUp(() {
    events = [];
    audio = MediaAudioCoordinator(
      startPlayback: () async => events.add('live-start'),
      stopPlayback: () async => events.add('live-stop'),
      prepareCall: (liveKit) async => events.add('call-$liveKit'),
    );
  });

  test('playback route can be said again only while live audio is owned', () async {
    final live = await audio.acquirePlayback(isCurrent: () => true);
    await audio.retainPlaybackRoute();
    expect(events, ['live-start', 'live-start']);
    await live!.release();
    await audio.retainPlaybackRoute();
    expect(events, ['live-start', 'live-start', 'live-stop']);
    final call = await audio.acquireCall(useLiveKit: false);
    await audio.retainPlaybackRoute();
    expect(events.last, 'call-false');
    await call.release();
  });

  test('registration is inert; a live lease releases exactly once', () async {
    final owner = Object();
    audio.registerPlayback(owner, () async => events.add('pause'));
    expect(events, isEmpty);
    final live = await audio.acquirePlayback(isCurrent: () => true);
    expect(live, isNotNull);
    await live!.release();
    await live.release();
    expect(events, ['live-start', 'live-stop']);
    audio.unregisterPlayback(owner);
  });

  test('stale or occupied playback cannot change native audio', () async {
    expect(await audio.acquirePlayback(isCurrent: () => false), isNull);
    final live = await audio.acquirePlayback(isCurrent: () => true);
    expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
    expect(events, ['live-start']);
    await live!.release();
  });

  test('call waits for local playback teardown then takes over', () async {
    final mediaClosed = Completer<void>();
    final live = await audio.acquirePlayback(isCurrent: () => true);
    audio.registerPlayback(Object(), () async {
      events.add('pause');
      await mediaClosed.future;
      events.add('peer-closed');
      await live!.release();
    });
    final connecting = audio.acquireCall(useLiveKit: false);
    await settle();
    expect(events, ['live-start', 'pause']);
    await audio.retainPlaybackRoute();
    expect(events, ['live-start', 'pause']);
    expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
    mediaClosed.complete();
    final call = await connecting;
    expect(events, [
      'live-start',
      'pause',
      'peer-closed',
      'live-stop',
      'call-false',
    ]);
    await live!.release();
    expect(events.last, 'call-false');
    await call.release();
    expect(events.last, 'call-false');
  });

  test('call reservation stops a queued live start immediately', () async {
    final callFuture = audio.acquireCall(useLiveKit: true);
    expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
    final call = await callFuture;
    expect(events, ['call-true']);
    await call.release();
    final live = await audio.acquirePlayback(isCurrent: () => true);
    expect(events.last, 'live-start');
    await live!.release();
  });

  test('late native live acquisition is cleaned before call prepare', () async {
    final starting = Completer<void>();
    audio = MediaAudioCoordinator(
      startPlayback: () async {
        events.add('live-starting');
        await starting.future;
        events.add('live-started');
      },
      stopPlayback: () async => events.add('live-stop'),
      prepareCall: (_) async => events.add('call'),
    );
    final pendingLive = audio.acquirePlayback(isCurrent: () => true);
    audio.registerPlayback(Object(), () async {
      await (await pendingLive)?.release();
    });
    await settle();
    final pendingCall = audio.acquireCall(useLiveKit: true);
    await settle();
    expect(events, ['live-starting']);
    starting.complete();
    expect(await pendingLive, isNull);
    final call = await pendingCall;
    expect(events, ['live-starting', 'live-started', 'live-stop', 'call']);
    await call.release();
  });

  test('acquire rechecks owner validity after native await', () async {
    var current = true;
    final started = Completer<void>();
    audio = MediaAudioCoordinator(
      startPlayback: () async => started.future,
      stopPlayback: () async => events.add('live-stop'),
      prepareCall: (_) async => events.add('call'),
    );
    final pending = audio.acquirePlayback(isCurrent: () => current);
    await settle();
    current = false;
    started.complete();
    expect(await pending, isNull);
    expect(events, ['live-stop']);
  });

  test(
    'live timeout does not unlock a still-running native operation',
    () async {
      final started = Completer<void>();
      audio = MediaAudioCoordinator(
        transitionTimeout: const Duration(milliseconds: 30),
        startPlayback: () async {
          events.add('live-starting');
          await started.future;
          events.add('live-started');
        },
        stopPlayback: () async => events.add('live-stop'),
        prepareCall: (_) async => events.add('call'),
      );
      await expectLater(
        audio.acquirePlayback(isCurrent: () => true),
        throwsA(isA<ApiError>()),
      );
      final callFuture = audio.acquireCall(useLiveKit: true);
      await settle();
      expect(events, ['live-starting']);
      started.complete();
      final call = await callFuture;
      expect(events, ['live-starting', 'live-started', 'live-stop', 'call']);
      await call.release();
    },
  );

  test(
    'call timeout preserves serialization until native prepare finishes',
    () async {
      final prepared = Completer<void>();
      audio = MediaAudioCoordinator(
        transitionTimeout: const Duration(milliseconds: 30),
        startPlayback: () async => events.add('live-start'),
        stopPlayback: () async => events.add('live-stop'),
        prepareCall: (_) async {
          events.add('call-preparing');
          await prepared.future;
          events.add('call-prepared');
        },
      );
      await expectLater(
        audio.acquireCall(useLiveKit: true),
        throwsA(isA<ApiError>()),
      );
      final playback = audio.acquirePlayback(isCurrent: () => true);
      await settle();
      expect(events, ['call-preparing']);
      prepared.complete();
      final live = await playback;
      expect(events, ['call-preparing', 'call-prepared', 'live-start']);
      await live!.release();
    },
  );

  test('cancelled call never applies native call configuration', () async {
    var current = true;
    final paused = Completer<void>();
    audio.registerPlayback(Object(), () => paused.future);
    final pending = audio.acquireCall(
      useLiveKit: true,
      isCurrent: () => current,
    );
    final failure = expectLater(pending, throwsA(isA<ApiError>()));
    current = false;
    paused.complete();
    await failure;
    await settle();
    expect(events, isEmpty);
    final live = await audio.acquirePlayback(isCurrent: () => true);
    await live!.release();
  });

  test('second call cannot steal an existing call reservation', () async {
    final call = await audio.acquireCall(useLiveKit: false);
    await expectLater(
      audio.acquireCall(useLiveKit: true),
      throwsA(isA<ApiError>()),
    );
    expect(events, ['call-false']);
    await call.release();
    final next = await audio.acquireCall(useLiveKit: true);
    await call.release();
    expect(await audio.acquirePlayback(isCurrent: () => true), isNull);
    await next.release();
  });

  test('removed player is never paused by later calls', () async {
    final removed = Object();
    audio.registerPlayback(removed, () async => events.add('removed'));
    audio.unregisterPlayback(removed);
    audio.registerPlayback(Object(), () async => events.add('active'));
    final call = await audio.acquireCall(useLiveKit: false);
    expect(events, ['active', 'call-false']);
    await call.release();
  });

  test(
    'failed native playback start rolls back before another owner',
    () async {
      audio = MediaAudioCoordinator(
        startPlayback: () async => throw StateError('native failed'),
        stopPlayback: () async => events.add('rollback'),
        prepareCall: (_) async => events.add('call'),
      );
      await expectLater(
        audio.acquirePlayback(isCurrent: () => true),
        throwsA(isA<ApiError>()),
      );
      final call = await audio.acquireCall(useLiveKit: false);
      expect(events, ['rollback', 'call']);
      await call.release();
    },
  );

  test(
    'failed live teardown blocks call rather than claiming success',
    () async {
      audio = MediaAudioCoordinator(
        startPlayback: () async {},
        stopPlayback: () async => throw StateError('stop failed'),
        prepareCall: (_) async => events.add('call'),
      );
      final live = await audio.acquirePlayback(isCurrent: () => true);
      audio.registerPlayback(Object(), () => live!.release());
      await expectLater(
        audio.acquireCall(useLiveKit: false),
        throwsA(isA<StateError>()),
      );
      expect(events, isEmpty);
    },
  );

  test(
    'stale playback release cannot stop a replacement live player',
    () async {
      final old = await audio.acquirePlayback(isCurrent: () => true);
      await old!.release();
      final fresh = await audio.acquirePlayback(isCurrent: () => true);
      await old.release();
      expect(events, ['live-start', 'live-stop', 'live-start']);
      await fresh!.release();
      expect(events.last, 'live-stop');
    },
  );

  test('failed stop can be retried on the same lease', () async {
    var stops = 0;
    audio = MediaAudioCoordinator(
      startPlayback: () async {},
      stopPlayback: () async {
        if (++stops == 1) throw StateError('transient stop');
      },
      prepareCall: (_) async {},
    );
    final live = await audio.acquirePlayback(isCurrent: () => true);
    await expectLater(live!.release(), throwsA(isA<StateError>()));
    await live.release();
    await live.release();
    expect(stops, 2);
    final call = await audio.acquireCall(useLiveKit: false);
    await call.release();
  });

  test('next acquisition retries orphaned failed stop once', () async {
    var stops = 0;
    audio = MediaAudioCoordinator(
      startPlayback: () async => events.add('start'),
      stopPlayback: () async {
        events.add('stop');
        if (++stops == 1) throw StateError('transient stop');
      },
      prepareCall: (_) async => events.add('call'),
    );
    final old = await audio.acquirePlayback(isCurrent: () => true);
    await expectLater(old!.release(), throwsA(isA<StateError>()));
    final fresh = await audio.acquirePlayback(isCurrent: () => true);
    expect(fresh, isNotNull);
    expect(events, ['start', 'stop', 'stop', 'start']);
    await old.release();
    expect(events.last, 'start');
    await fresh!.release();
  });

  test('call retries orphan but never advances past another failure', () async {
    var stops = 0;
    audio = MediaAudioCoordinator(
      startPlayback: () async {},
      stopPlayback: () async {
        if (++stops < 3) throw StateError('temporarily unavailable');
      },
      prepareCall: (_) async => events.add('call'),
    );
    final old = await audio.acquirePlayback(isCurrent: () => true);
    await expectLater(old!.release(), throwsA(isA<StateError>()));
    await expectLater(
      audio.acquireCall(useLiveKit: false),
      throwsA(isA<StateError>()),
    );
    await settle();
    expect(events, isEmpty);
    final call = await audio.acquireCall(useLiveKit: false);
    expect(stops, 3);
    expect(events, ['call']);
    await old.release();
    expect(stops, 3);
    await call.release();
  });

  test('failed initialization and rollback allow a safe later retry', () async {
    var starts = 0, stops = 0;
    audio = MediaAudioCoordinator(
      startPlayback: () async {
        if (++starts == 1) throw StateError('start failed');
      },
      stopPlayback: () async {
        if (++stops == 1) throw StateError('stop failed');
      },
      prepareCall: (_) async {},
    );
    await expectLater(
      audio.acquirePlayback(isCurrent: () => true),
      throwsA(isA<StateError>()),
    );
    final live = await audio.acquirePlayback(isCurrent: () => true);
    expect(live, isNotNull);
    expect(starts, 2);
    expect(stops, 2);
    await live!.release();
  });
}
