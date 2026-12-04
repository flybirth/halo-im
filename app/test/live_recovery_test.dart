import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/live/live_controller.dart';

import 'live_controller_test.dart' show FakePlayback;
import 'live_realtime_test.dart' show LiveRealtimeFixture;
import 'support/fakes.dart';

class RecoveryFixture {
  RecoveryFixture() {
    business = ApiFixture((request) {
      if (request.path.endsWith('/status')) {
        statusRequests++;
        return onStatus?.call(request) ?? status();
      }
      if (request.path.endsWith('/refresh')) return reply({}, status: 401);
      return ok([]);
    });
  }

  late final ApiFixture business;
  final player = FakePlayback();
  late final LiveController live;
  Handler? onStatus;
  int statusRequests = 0;
  String identity = 'stream';
  bool disposed = false;

  ResponseBody status() => ok({
    'status': 'live',
    'playback_url':
        'webrtc://live.example.test/$identity?txSecret=signature$statusRequests',
    'playback_hls_url': 'https://live.example.test/$identity.m3u8',
    'playback_flv_url': 'https://live.example.test/$identity.flv',
  });

  Future<void> initialize(WidgetTester tester) async {
    await business.vault.save(session());
    live = LiveController(
      api: business.api,
      streamId: 'stream',
      playback: player,
    );
    addTearDown(close);
    unawaited(live.refresh());
    await flush(tester);
    expect(statusRequests, 1);
    expect(player.urls, hasLength(1));
    expect(live.busy, isFalse);
  }

  void fail({bool recoverable = true}) =>
      live.failedPlayback('直播连接暂时中断，请重试', recoverable: recoverable);

  void close() {
    if (disposed) return;
    disposed = true;
    live.dispose();
  }
}

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(microseconds: 1));
  }
}

Future<void> advance(WidgetTester tester, int seconds) async {
  await tester.pump(Duration(seconds: seconds));
  await flush(tester);
}

void main() {
  testWidgets('explicit play after cancelling recovery retries in one action', (
    tester,
  ) async {
    final f = RecoveryFixture();
    await f.initialize(tester);
    f.fail();
    await f.live.setPlaybackRequested(false);
    expect(f.live.reconnecting, isFalse);
    unawaited(f.live.setPlaybackRequested(true));
    await flush(tester);
    expect(f.statusRequests, 2);
    expect(f.player.urls, hasLength(2));
    expect(f.live.playbackError, isEmpty);
    expect(f.player.commands.last, 'play');
    f.fail();
    await advance(tester, 1);
    expect(f.statusRequests, 3);
  });

  testWidgets(
    'ordinary poll configuration error cancels pending media recovery',
    (tester) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      f.fail();
      f.onStatus = (_) => reply({'unexpected': true});
      unawaited(f.live.refresh());
      await flush(tester);
      expect(f.live.reconnecting, isFalse);
      await advance(tester, 60);
      expect(f.statusRequests, 2);
      expect(f.player.urls, hasLength(1));
    },
  );

  for (final event in [
    'live.stopped',
    'live.host.expired',
    'live.permission_revoked',
  ]) {
    testWidgets('$event immediately cancels automatic recovery', (
      tester,
    ) async {
      final f = LiveRealtimeFixture();
      var closed = false;
      addTearDown(() {
        if (!closed) f.close();
      });
      f.live.start();
      await flush(tester);
      f.socket.emit({'type': 'ready'});
      await flush(tester);
      f.socket.accept();
      await flush(tester);
      expect(f.live.live, isTrue);
      f.live.failedPlayback('直播连接暂时中断', recoverable: true);
      expect(f.live.reconnecting, isTrue);
      f.status = 'ended';
      f.event(event);
      await flush(tester);
      expect(f.live.reconnecting, isFalse);
      expect(f.live.live, isFalse);
      final requests = f.business.adapter.requests.length;
      await advance(tester, 2);
      expect(f.business.adapter.requests, hasLength(requests));
      expect(f.player.urls, hasLength(1));
      expect(f.player.commands.last, 'pause');
      f.close();
      closed = true;
    });
  }

  testWidgets(
    'transient failure pauses then reconnects with a fresh signed URL',
    (tester) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      f.fail();
      await flush(tester);
      expect(f.live.reconnecting, isTrue);
      expect(f.player.commands.last, 'pause');
      expect(f.statusRequests, 1);
      await tester.pump(const Duration(milliseconds: 999));
      expect(f.statusRequests, 1);
      await tester.pump(const Duration(milliseconds: 1));
      await flush(tester);
      expect(f.statusRequests, 2);
      expect(f.player.urls, hasLength(2));
      expect(f.player.urls.last, endsWith('txSecret=signature2'));
      expect(f.player.commands.last, 'play');
      expect(f.live.reconnecting, isFalse);
      expect(f.live.playbackError, isEmpty);
      expect(f.player.urls.every((url) => url.startsWith('webrtc://')), isTrue);
    },
  );

  testWidgets(
    'three 1/2/4-second attempts survive polls and signature rotation',
    (tester) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      for (final delay in [1, 2, 4]) {
        f.fail();
        unawaited(f.live.refresh());
        await flush(tester);
        final requestsBefore = f.statusRequests;
        final opensBefore = f.player.urls.length;
        expect(f.live.reconnecting, isTrue);
        await tester.pump(
          Duration(seconds: delay) - const Duration(milliseconds: 1),
        );
        expect(f.statusRequests, requestsBefore);
        await tester.pump(const Duration(milliseconds: 1));
        await flush(tester);
        expect(f.statusRequests, requestsBefore + 1);
        expect(f.player.urls, hasLength(opensBefore + 1));
        expect(f.live.reconnecting, isFalse);
      }
      f.fail();
      expect(f.live.reconnecting, isFalse);
      final requestsBefore = f.statusRequests;
      final opensBefore = f.player.urls.length;
      await advance(tester, 60);
      expect(f.statusRequests, requestsBefore);
      expect(f.player.urls, hasLength(opensBefore));
      expect(f.live.playbackError, isNotEmpty);
      f.close();
    },
  );

  testWidgets('explicit retry resets budget but background return does not', (
    tester,
  ) async {
    final f = RecoveryFixture();
    await f.initialize(tester);
    for (final delay in [1, 2, 4]) {
      f.fail();
      await advance(tester, delay);
    }
    await f.live.foreground(false);
    unawaited(f.live.foreground(true));
    await flush(tester);
    f.fail();
    expect(f.live.reconnecting, isFalse);
    unawaited(f.live.refresh(retryPlayback: true));
    await flush(tester);
    f.fail();
    expect(f.live.reconnecting, isTrue);
    final before = f.statusRequests;
    await advance(tester, 1);
    expect(f.statusRequests, before + 1);
    expect(f.live.playbackError, isEmpty);
  });

  testWidgets('a genuinely different stream identity gets its own budget', (
    tester,
  ) async {
    final f = RecoveryFixture();
    await f.initialize(tester);
    for (final delay in [1, 2, 4]) {
      f.fail();
      await advance(tester, delay);
    }
    f.identity = 'new-stream';
    unawaited(f.live.refresh());
    await flush(tester);
    f.fail();
    expect(f.live.reconnecting, isTrue);
    final before = f.statusRequests;
    await advance(tester, 1);
    expect(f.statusRequests, before + 1);
    expect(f.player.urls.last, contains('/new-stream?'));
  });

  for (final kind in ['unknown', 'auth', 'config', 'signature']) {
    testWidgets(
      'terminal $kind playback errors never automatically reconnect',
      (tester) async {
        final f = RecoveryFixture();
        await f.initialize(tester);
        final reason = switch (kind) {
          'auth' => '直播观看权限已失效',
          'config' => '直播配置暂不可用',
          'signature' => 'webrtc://example.test/a?txSecret=must-not-leak',
          _ => 'unclassified native error',
        };
        f.live.failedPlayback(reason);
        expect(f.live.reconnecting, isFalse);
        await advance(tester, 60);
        expect(f.statusRequests, 1);
        expect(f.player.urls, hasLength(1));
        expect(f.live.playbackError, isNot(contains('must-not-leak')));
        expect(f.player.commands.last, 'pause');
      },
    );
  }

  for (final status in [408, 429, 500, 502, 503]) {
    testWidgets(
      'HTTP $status refresh failures consume a bounded recovery budget',
      (tester) async {
        final f = RecoveryFixture();
        await f.initialize(tester);
        f.onStatus = (_) => reply({}, status: status);
        f.fail();
        await advance(tester, 1);
        expect(f.statusRequests, 2);
        expect(f.live.reconnecting, isTrue);
        await advance(tester, 2);
        expect(f.statusRequests, 3);
        expect(f.live.reconnecting, isTrue);
        await advance(tester, 4);
        expect(f.statusRequests, 4);
        expect(f.live.reconnecting, isFalse);
        await advance(tester, 60);
        expect(f.statusRequests, 4);
        expect(f.player.urls, hasLength(1));
        expect(f.player.commands.last, 'pause');
      },
    );
  }

  for (final type in [
    DioExceptionType.connectionError,
    DioExceptionType.connectionTimeout,
    DioExceptionType.sendTimeout,
    DioExceptionType.receiveTimeout,
  ]) {
    testWidgets('typed $type can recover without reusing an old signature', (
      tester,
    ) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      f.onStatus = (request) =>
          throw DioException(requestOptions: request, type: type);
      f.fail();
      await advance(tester, 1);
      expect(f.live.reconnecting, isTrue);
      expect(f.player.urls, hasLength(1));
      f.onStatus = null;
      await advance(tester, 2);
      expect(f.player.urls, hasLength(2));
      expect(f.player.urls.last, endsWith('txSecret=signature3'));
      expect(f.live.reconnecting, isFalse);
    });
  }

  for (final failure in ['401', '403', '400', 'badCertificate', 'malformed']) {
    testWidgets('status $failure permanently stops automatic recovery', (
      tester,
    ) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      f.onStatus = (request) => switch (failure) {
        'badCertificate' => throw DioException(
          requestOptions: request,
          type: DioExceptionType.badCertificate,
        ),
        'malformed' => reply({'invalid': true}),
        _ => reply({}, status: int.parse(failure)),
      };
      f.fail();
      await advance(tester, 1);
      expect(f.statusRequests, 2);
      expect(f.live.reconnecting, isFalse);
      await advance(tester, 60);
      expect(f.statusRequests, 2);
      expect(f.player.urls, hasLength(1));
      expect(f.player.commands.last, 'pause');
      if (failure == '401') expect(f.live.sessionValid, isFalse);
    });
  }

  for (final blocker in [
    'paused',
    'background',
    'covered',
    'call',
    'logout',
    'switch',
    'ended',
    'dispose',
  ]) {
    testWidgets(
      '$blocker cancels queued recovery without later network/media',
      (tester) async {
        final f = RecoveryFixture();
        await f.initialize(tester);
        f.fail();
        switch (blocker) {
          case 'paused':
            await f.live.setPlaybackRequested(false);
          case 'background':
            await f.live.foreground(false);
          case 'covered':
            await f.live.visible(false);
          case 'call':
            await f.live.interrupted(true);
          case 'logout':
            await f.business.vault.clear();
          case 'switch':
            await f.business.vault.save(session(user: 'user-b'));
          case 'ended':
            f.onStatus = (_) => ok({'status': 'ended'});
            unawaited(f.live.refresh());
            await flush(tester);
          case 'dispose':
            f.close();
        }
        expect(f.live.reconnecting, isFalse);
        final before = f.statusRequests;
        await advance(tester, 60);
        expect(f.statusRequests, before);
        expect(f.player.urls, hasLength(1));
        if (blocker != 'dispose') expect(f.player.commands.last, 'pause');
      },
    );
  }

  for (final blocker in [
    'paused',
    'background',
    'covered',
    'call',
    'logout',
    'switch',
    'dispose',
  ]) {
    testWidgets('late recovery response cannot reconnect after $blocker', (
      tester,
    ) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      final held = Completer<ResponseBody>();
      f.onStatus = (_) => held.future;
      f.fail();
      await advance(tester, 1);
      expect(f.statusRequests, 2);
      expect(f.live.busy, isTrue);
      switch (blocker) {
        case 'paused':
          await f.live.setPlaybackRequested(false);
        case 'background':
          await f.live.foreground(false);
        case 'covered':
          await f.live.visible(false);
        case 'call':
          await f.live.interrupted(true);
        case 'logout':
          await f.business.vault.clear();
        case 'switch':
          await f.business.vault.save(session(user: 'user-b'));
        case 'dispose':
          f.close();
      }
      held.complete(f.status());
      await flush(tester);
      expect(f.live.reconnecting, isFalse);
      expect(f.player.urls, hasLength(1));
      await advance(tester, 60);
      expect(f.statusRequests, 2);
    });
  }

  testWidgets(
    'recovery waits for a busy status call then requests its own URL',
    (tester) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      final held = Completer<ResponseBody>();
      f.onStatus = (_) => held.future;
      unawaited(f.live.refresh());
      await flush(tester);
      f.fail();
      await advance(tester, 1);
      expect(f.statusRequests, 2);
      expect(f.live.reconnecting, isTrue);
      f.onStatus = null;
      held.complete(f.status());
      await flush(tester);
      expect(f.statusRequests, 3);
      expect(f.player.urls, hasLength(2));
      expect(f.player.urls.last, endsWith('txSecret=signature3'));
      expect(f.live.reconnecting, isFalse);
    },
  );

  for (final staleFailure in [false, true]) {
    testWidgets(
      'explicit retry supersedes in-flight automatic response error=$staleFailure',
      (tester) async {
        final f = RecoveryFixture();
        await f.initialize(tester);
        final held = Completer<ResponseBody>();
        f.onStatus = (_) => held.future;
        f.fail();
        await advance(tester, 1);
        unawaited(f.live.refresh(retryPlayback: true));
        f.onStatus = null;
        held.complete(staleFailure ? reply({}, status: 403) : f.status());
        await flush(tester);
        expect(f.statusRequests, 3);
        expect(f.player.urls, hasLength(2));
        expect(f.player.urls.last, endsWith('txSecret=signature3'));
        expect(f.live.error, isEmpty);
        expect(f.live.playbackError, isEmpty);
        expect(f.live.reconnecting, isFalse);
      },
    );
  }

  testWidgets('HLS-only response stops recovery without switching protocols', (
    tester,
  ) async {
    final f = RecoveryFixture();
    await f.initialize(tester);
    f.onStatus = (_) => ok({
      'status': 'live',
      'playback_url': 'https://live.example.test/a.m3u8',
      'playback_flv_url': 'https://live.example.test/a.flv',
    });
    f.fail();
    await advance(tester, 1);
    expect(f.live.reconnecting, isFalse);
    expect(f.live.playbackError, contains('快直播地址'));
    expect(f.player.urls, hasLength(1));
    await advance(tester, 60);
    expect(f.statusRequests, 2);
  });

  testWidgets('unknown synchronous open error terminates the recovery loop', (
    tester,
  ) async {
    final f = RecoveryFixture();
    await f.initialize(tester);
    f.player.fail = (_) => true;
    f.fail();
    await advance(tester, 1);
    expect(f.live.reconnecting, isFalse);
    expect(f.player.urls, hasLength(2));
    expect(f.player.commands.last, 'pause');
    await advance(tester, 60);
    expect(f.statusRequests, 2);
  });

  testWidgets(
    'busy notification is immediate and does not report terminal state',
    (tester) async {
      final f = RecoveryFixture();
      await f.initialize(tester);
      final held = Completer<ResponseBody>();
      f.onStatus = (_) => held.future;
      final observed = <bool>[];
      f.live.addListener(() => observed.add(f.live.busy));
      final loading = f.live.refresh(retryPlayback: true);
      expect(observed, [true]);
      held.complete(f.status());
      await flush(tester);
      await loading;
      expect(observed.last, isFalse);
    },
  );
}
