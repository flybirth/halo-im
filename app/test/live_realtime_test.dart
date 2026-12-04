import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/system_realtime.dart';
import 'package:linkx_flutter/live/live_controller.dart';

import 'live_controller_test.dart' show FakePlayback;
import 'support/fakes.dart';
import 'system_realtime_test.dart' show FakeRealtimeSocket;

Future<void> flushRealtime() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class LiveRealtimeFixture {
  LiveRealtimeFixture({Handler? handler, bool offline = false}) {
    business = ApiFixture(handler ?? respond);
    business.vault.session = session();
    realtime = SystemRealtimeClient(
      api: business.api,
      socketFactory: (_) async {
        if (offline) throw StateError('offline fixture');
        return socket;
      },
    );
    live = LiveController(
      api: business.api,
      streamId: 'stream',
      playback: player,
      realtime: realtime,
    );
  }

  late final ApiFixture business;
  late final SystemRealtimeClient realtime;
  late final LiveController live;
  final socket = FakeRealtimeSocket();
  final player = FakePlayback();
  String status = 'live';
  List<Json> rows = [
    {'id': 1, 'content': 'first'},
  ];

  ResponseBody respond(RequestOptions request) {
    if (request.path.endsWith('/status')) {
      return ok({
        'status': status,
        'playback_url': 'webrtc://live.example.test/stream',
      });
    }
    if (request.path.endsWith('/send')) {
      return ok({'id': 5, 'content': 'own message'});
    }
    return ok({'messages': rows});
  }

  Future<void> ready() async {
    live.start();
    await flushRealtime();
    socket.emit({'type': 'ready'});
    await flushRealtime();
    socket.accept();
    await flushRealtime();
  }

  void event(String type, {Json? payload, String channel = 'live:stream'}) {
    socket.emit({'type': type, 'channel': channel, 'payload': payload ?? {}});
  }

  void close() {
    live.dispose();
    realtime.dispose();
  }
}

void main() {
  test(
    'existing live channel delivers chat once without remounting media',
    () async {
      final f = LiveRealtimeFixture();
      addTearDown(f.close);
      await f.ready();
      f.live.start();
      expect(f.socket.frames('subscribe'), hasLength(1));
      f.event(
        'live.chat.message',
        payload: {
          'message': {'id': 2, 'content': 'realtime'},
        },
      );
      f.event(
        'live.chat.message',
        payload: {
          'message': {'id': 2, 'content': 'realtime'},
        },
      );
      f.event(
        'live.chat.message',
        channel: 'live:other',
        payload: {
          'message': {'id': 3, 'content': 'not this stream'},
        },
      );
      await flushRealtime();
      expect(f.live.chat.map((row) => row['id']), [1, 2]);
      expect(f.player.urls, hasLength(1));
      expect(f.socket.frames('auth').single['client'], 'flutter');
    },
  );

  test(
    'realtime and own send IDs never advance the HTTP catch-up cursor',
    () async {
      final f = LiveRealtimeFixture();
      addTearDown(f.close);
      await f.ready();
      f.event(
        'live.chat.message',
        payload: {
          'message': {'id': 3, 'content': 'arrived before second'},
        },
      );
      await flushRealtime();
      f.rows = [
        {'id': 2, 'content': 'missed over websocket'},
        {'id': 3, 'content': 'arrived before second'},
      ];
      f.socket.emit({'type': 'resync_required', 'channel': 'live:stream'});
      await flushRealtime();
      expect(f.live.chat.map((row) => row['id']), [1, 2, 3]);
      final chatRequests = f.business.adapter.requests.where(
        (request) => request.path.endsWith('/chat'),
      );
      expect(chatRequests.last.queryParameters['after_id'], 1);
      expect(await f.live.send('own message'), isTrue);
      f.rows = [
        {'id': 4, 'content': 'before own message'},
        {'id': 5, 'content': 'own message'},
      ];
      await f.live.refreshChat();
      expect(chatRequests.last.queryParameters['after_id'], 3);
      expect(f.live.chat.map((row) => row['id']), [1, 2, 3, 4, 5]);
    },
  );

  test('terminal event during an HTTP snapshot forces another authoritative refresh', () async {
    final held = Completer<ResponseBody>();
    var holdStatus = false;
    var heldOnce = false;
    late LiveRealtimeFixture f;
    f = LiveRealtimeFixture(
      handler: (request) {
        if (request.path.endsWith('/status') && holdStatus && !heldOnce) {
          heldOnce = true;
          return held.future;
        }
        return f.respond(request);
      },
    );
    addTearDown(f.close);
    await f.ready();
    holdStatus = true;
    final refresh = f.live.refresh();
    await flushRealtime();
    expect(heldOnce, isTrue);
    f.status = 'stopped';
    f.event('live.stopped');
    await flushRealtime();
    held.complete(
      ok({
        'status': 'live',
        'playback_url': 'webrtc://live.example.test/stream',
      }),
    );
    await refresh;
    await flushRealtime();
    expect(f.live.live, isFalse);
    expect(f.player.commands.last, 'pause');
    expect(f.player.urls, hasLength(1));
  });

  test(
    'covered resync waits for visibility and cannot override manual pause',
    () async {
      final f = LiveRealtimeFixture();
      addTearDown(f.close);
      await f.ready();
      await f.live.setPlaybackRequested(false);
      await f.live.visible(false);
      final requests = f.business.adapter.requests.length;
      final plays = f.player.resumes;
      f.event('live.ready');
      f.socket.emit({'type': 'resync_required', 'channel': 'live:stream'});
      await flushRealtime();
      expect(f.business.adapter.requests, hasLength(requests));
      await f.live.visible(true);
      await flushRealtime();
      expect(f.business.adapter.requests.length, greaterThan(requests));
      expect(f.player.resumes, plays);
      expect(f.live.wantsPlayback, isFalse);
    },
  );

  test(
    'socket failure keeps periodic HTTP chat fallback and playback usable',
    () async {
      final f = LiveRealtimeFixture(offline: true);
      addTearDown(f.close);
      f.live.start();
      await flushRealtime();
      expect(f.live.live, isTrue);
      expect(f.player.urls, hasLength(1));
      f.rows = [
        {'id': 2, 'content': 'HTTP fallback'},
      ];
      await Future<void>.delayed(const Duration(milliseconds: 3100));
      await flushRealtime();
      expect(f.live.chat.map((row) => row['id']), [1, 2]);
      expect(f.live.error, isEmpty);
      expect(f.player.closes, 0);
    },
  );

  test('leaving unsubscribes and ignores a queued event', () async {
    final f = LiveRealtimeFixture();
    await f.ready();
    final requests = f.business.adapter.requests.length;
    f.event(
      'live.chat.message',
      payload: {
        'message': {'id': 2, 'content': 'arrived after leaving'},
      },
    );
    f.close();
    await flushRealtime();
    expect(f.live.chat.map((row) => row['id']), [1]);
    expect(f.business.adapter.requests, hasLength(requests));
    expect(f.socket.frames('unsubscribe').single['channel'], 'live:stream');
    expect(f.socket.closes, 1);
  });
}
