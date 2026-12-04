import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/app_environment.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/runtime_origins.dart';
import 'package:linkx_flutter/core/system_realtime.dart';

import 'support/fakes.dart';

class FakeRealtimeSocket implements RealtimeSocket {
  final incoming = StreamController<dynamic>();
  final sent = <Json>[];
  int closes = 0;
  bool failSend = false, failClose = false;
  @override
  Stream<dynamic> get messages => incoming.stream;
  @override
  void send(String message) {
    if (failSend) throw StateError('offline');
    sent.add(Map<String, dynamic>.from(jsonDecode(message) as Map));
  }

  @override
  Future<void> close() async {
    closes++;
    await incoming.close();
    if (failClose) throw StateError('native close failed');
  }

  void emit(Json event) => incoming.add(jsonEncode(event));
  List<Json> frames(String type) =>
      sent.where((m) => m['type'] == type).toList();
  void accept() {
    final subscribe = frames('subscribe').last;
    emit({
      'type': 'subscribed',
      'channel': subscribe['channel'],
      'request_id': subscribe['request_id'],
    });
  }
}

class RealtimeFixture {
  RealtimeFixture({RealtimeSocketFactory? factory, BusinessApi? api}) {
    client = SystemRealtimeClient(
      api: api ?? business.api,
      socketFactory: (uri) async {
        urls.add(uri);
        if (factory != null) return factory(uri);
        final socket = FakeRealtimeSocket();
        sockets.add(socket);
        return socket;
      },
      connectTimeout: const Duration(seconds: 1),
      subscriptionTimeout: const Duration(seconds: 1),
      heartbeatInterval: const Duration(seconds: 1),
      reconnectDelays: const [
        Duration(milliseconds: 10),
        Duration(milliseconds: 20),
      ],
    );
  }
  final business = ApiFixture((_) => ok());
  final sockets = <FakeRealtimeSocket>[];
  final urls = <Uri>[];
  final events = <Json>[];
  int resyncs = 0;
  late final SystemRealtimeClient client;

  Future<SystemRealtimeSubscription> subscribe(WidgetTester tester) async {
    final sub = await client.subscribeLive(
      'stream_1',
      onEvent: events.add,
      onResync: () => resyncs++,
    );
    await tester.pump();
    return sub;
  }

  Future<void> ready(WidgetTester tester, [FakeRealtimeSocket? value]) async {
    final socket = value ?? sockets.last;
    socket.emit({'type': 'ready'});
    await tester.pump();
    socket.accept();
    await tester.pump();
  }

  void event(int id, int sequence, {String channel = 'live:stream_1'}) {
    sockets.last.emit({
      'type': 'live.chat.message',
      'channel': channel,
      'event_id': id,
      'sequence': sequence,
      'payload': {
        'message': {'id': id, 'content': 'hello'},
      },
    });
  }
}

class RedirectHttpClient implements HttpClient {
  final request = RedirectHttpRequest();
  final urls = <Uri>[];
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    urls.add(url);
    return request;
  }

  @override
  void close({bool force = false}) => closed = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RedirectHttpRequest implements HttpClientRequest {
  @override
  bool followRedirects = true;
  @override
  final HttpHeaders headers = FakeHttpHeaders();
  @override
  Future<HttpClientResponse> close() async => RedirectHttpResponse();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  List<String>? operator [](String name) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RedirectHttpResponse implements HttpClientResponse {
  @override
  int get statusCode => 302;
  @override
  final HttpHeaders headers = FakeHttpHeaders();
  @override
  Future<Socket> detachSocket() async => ClosedHttpSocket();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ClosedHttpSocket implements Socket {
  @override
  void destroy() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<RealtimeFixture> setup({RealtimeSocketFactory? factory}) async {
    final fixture = RealtimeFixture(factory: factory);
    await fixture.business.vault.save(session());
    addTearDown(fixture.client.dispose);
    return fixture;
  }

  testWidgets(
    'auth is a frame; ready/subscribe/replay use the unchanged protocol',
    (tester) async {
      final f = await setup();
      final sub = await f.subscribe(tester);
      final socket = f.sockets.single;
      expect(f.urls.single.toString(), 'wss://im.example.test/realtime/ws');
      expect(f.urls.single.hasQuery, isFalse);
      expect(f.business.adapter.requests, isEmpty);
      expect(socket.sent.single, {
        'type': 'auth',
        'request_id': 'auth-1',
        'token': 'business-token',
        'client': 'flutter',
        'protocol_version': 1,
        'last_sequence': 0,
      });
      var settled = false;
      final connection = f.client.connect().then((value) {
        settled = true;
        return value;
      });
      expect(settled, isFalse);
      expect(sub.active, isFalse);
      await f.ready(tester);
      expect(await connection, isTrue);
      expect(sub.active, isTrue);
      expect(f.resyncs, 1);
      expect(socket.frames('resync').single, {
        'type': 'resync',
        'channels': ['live:stream_1'],
        'sequences': {'live:stream_1': 0},
      });
      f.client.dispose();
    },
  );

  testWidgets(
    'malformed, unrelated and duplicate events never dispatch twice',
    (tester) async {
      final f = await setup();
      await f.subscribe(tester);
      f.event(1, 1); // Never route business events before auth.
      await tester.pump();
      expect(f.events, isEmpty);
      await f.ready(tester);
      f.sockets.single.incoming.add('{broken');
      f.sockets.single.incoming.add('[]');
      f.sockets.single.incoming.add(List<int>.filled(128 * 1024 + 1, 32));
      f.sockets.single.incoming.add(utf8.encode('{"type":"pong"}'));
      f.event(2, 1, channel: 'live:another');
      f.event(3, 1);
      f.event(3, 1);
      await tester.pump();
      expect(f.events.map((e) => e['event_id']), [3]);
      f.client.dispose();
    },
  );

  testWidgets(
    'sequence gaps request HTTP snapshot and replay from previous cursor',
    (tester) async {
      final f = await setup();
      await f.subscribe(tester);
      await f.ready(tester);
      f.event(1, 1);
      f.event(3, 3);
      await tester.pump();
      expect(f.resyncs, 2);
      expect(f.sockets.single.frames('resync').last['sequences'], {
        'live:stream_1': 1,
      });
      f.event(
        2,
        2,
      ); // Older replay fills the missing chat item; cursor stays at 3.
      f.event(3, 3);
      f.sockets.single.emit({
        'type': 'resync_required',
        'channel': 'live:stream_1',
      });
      await tester.pump();
      expect(f.events.map((e) => e['event_id']), [1, 3, 2]);
      expect(f.resyncs, 3);
      f.client.dispose();
    },
  );

  testWidgets(
    'reconnect reauthorizes, resubscribes and restores snapshots/cursor',
    (tester) async {
      final f = await setup();
      final sub = await f.subscribe(tester);
      await f.ready(tester);
      f.event(7, 7);
      await tester.pump();
      await f.sockets.single.incoming.close();
      await tester.pump();
      expect(sub.active, isFalse);
      await tester.pump(const Duration(milliseconds: 10));
      expect(f.sockets.length, 2);
      expect(f.sockets.last.frames('auth').single['last_sequence'], 7);
      await f.ready(tester);
      expect(sub.active, isTrue);
      expect(f.resyncs, 2);
      expect(f.sockets.last.frames('resync').last['sequences'], {
        'live:stream_1': 7,
      });
      f.client.dispose();
    },
  );

  testWidgets(
    'timed-out factory result closes without credentials or old callbacks',
    (tester) async {
      final pending = Completer<RealtimeSocket>();
      final late = FakeRealtimeSocket();
      final replacement = FakeRealtimeSocket();
      var attempts = 0;
      final f = await setup(
        factory: (_) =>
            ++attempts == 1 ? pending.future : Future.value(replacement),
      );
      await f.subscribe(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 10));
      pending.complete(late);
      await tester.pump();
      expect(late.closes, 1);
      expect(late.sent, isEmpty);
      await f.ready(tester, replacement);
      expect(f.client.connected, isTrue);
      f.client.dispose();
    },
  );

  testWidgets('dispose during connect closes late socket and never retries', (
    tester,
  ) async {
    final pending = Completer<RealtimeSocket>();
    final socket = FakeRealtimeSocket()..failClose = true;
    final f = await setup(factory: (_) => pending.future);
    await f.subscribe(tester);
    final connect = f.client.connect();
    f.client.dispose();
    expect(await connect, isFalse);
    pending.complete(socket);
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    expect(socket.sent, isEmpty);
    expect(socket.closes, 1);
    expect(f.urls.length, 1);
  });

  testWidgets(
    'subscription timeout and rejected auth retain retryable HTTP fallback',
    (tester) async {
      final f = await setup();
      final sub = await f.subscribe(tester);
      f.sockets.last.emit({'type': 'error', 'code': 'unauthorized'});
      await tester.pump();
      expect(sub.active, isFalse);
      await tester.pump(const Duration(milliseconds: 10));
      f.sockets.last.emit({'type': 'ready'});
      await tester.pump();
      await tester.pump(const Duration(seconds: 1)); // No subscribed ack.
      expect(f.sockets.last.closes, 1);
      expect(f.client.connected, isFalse);
      await tester.pump(const Duration(milliseconds: 10));
      await f.ready(tester);
      expect(sub.active, isTrue);
      f.client.dispose();
    },
  );

  testWidgets('forbidden channel does not claim active; refreshes HTTP state', (
    tester,
  ) async {
    final f = await setup();
    final sub = await f.subscribe(tester);
    f.sockets.single.emit({'type': 'ready'});
    await tester.pump();
    f.sockets.single.emit({
      'type': 'error',
      'code': 'forbidden',
      'channel': 'live:stream_1',
    });
    await tester.pump();
    expect(sub.active, isFalse);
    expect(f.resyncs, 1);
    expect(f.client.connected, isTrue);
    f.client.dispose();
  });

  testWidgets(
    'same-channel subscribers share transport; last dispose unsubscribes',
    (tester) async {
      final f = await setup();
      final first = await f.subscribe(tester);
      final second = await f.subscribe(tester);
      await f.ready(tester);
      expect(f.sockets.single.frames('subscribe').length, 1);
      first.dispose();
      expect(f.sockets.single.frames('unsubscribe'), isEmpty);
      f.event(1, 1);
      await tester.pump();
      expect(f.events.length, 1);
      second.dispose();
      await tester.pump();
      expect(
        f.sockets.single.frames('unsubscribe').single['channel'],
        'live:stream_1',
      );
      expect(f.sockets.single.closes, 1);
    },
  );

  testWidgets(
    'old session socket cannot deliver/reconnect as a newly signed-in user',
    (tester) async {
      final f = await setup();
      await f.subscribe(tester);
      await f.ready(tester);
      await f.business.vault.clear();
      await f.business.vault.save(session(user: 'user-b', token: 'new-secret'));
      f.event(1, 1);
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(f.events, isEmpty);
      expect(f.sockets.single.closes, 1);
      expect(f.urls.length, 1);
      expect(await f.client.connect(), isFalse);
    },
  );

  testWidgets('account switch during factory wait never sends either token', (
    tester,
  ) async {
    final pending = Completer<RealtimeSocket>();
    final socket = FakeRealtimeSocket();
    final f = await setup(factory: (_) => pending.future);
    await f.subscribe(tester);
    await f.business.vault.clear();
    await f.business.vault.save(session(user: 'user-b'));
    pending.complete(socket);
    await tester.pump();
    expect(socket.closes, 1);
    expect(socket.sent, isEmpty);
  });

  testWidgets(
    'test environment derives same-host WSS and rejects production origin',
    (tester) async {
      final fixture = ApiFixture((_) => ok());
      await fixture.vault.save(session());
      final environment = AppEnvironment.fromDefines(
        name: 'test',
        testOrigin: 'https://test.linkx.buzz',
      );
      final origins = RuntimeOrigins(
        documentUrl: '',
        dio: fixture.dio,
        store: fixture.store,
        environment: environment,
      );
      final api = BusinessApi(
        dio: fixture.dio,
        origins: origins,
        vault: fixture.vault,
        platformId: 2,
      );
      final f = RealtimeFixture(api: api);
      addTearDown(f.client.dispose);
      await f.subscribe(tester);
      expect(f.urls.single.toString(), 'wss://test.linkx.buzz/realtime/ws');
      f.client.dispose();
      origins.current = Uri.parse('https://im.example.test');
      final blocked = RealtimeFixture(api: api);
      addTearDown(blocked.client.dispose);
      await blocked.subscribe(tester);
      expect(blocked.urls, isEmpty);
      expect(blocked.client.connected, isFalse);
      blocked.client.dispose();
    },
  );

  testWidgets('missing heartbeat reconnects; pong keeps a healthy socket', (
    tester,
  ) async {
    final f = await setup();
    await f.subscribe(tester);
    await f.ready(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
      f.sockets.single.emit({'type': 'pong'});
      await tester.pump();
    }
    expect(f.sockets.single.closes, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(f.sockets.single.closes, 1);
    await tester.pump(const Duration(milliseconds: 10));
    expect(f.sockets.length, 2);
    f.client.dispose();
  });

  testWidgets(
    'callback disposal and send/close errors do not escape async handlers',
    (tester) async {
      final f = await setup();
      var resyncs = 0;
      await f.client.subscribeLive(
        'stream_1',
        onEvent: (_) => throw StateError('view gone'),
        onResync: () {
          if (++resyncs > 1) f.client.dispose();
        },
      );
      await tester.pump();
      await f.ready(tester);
      f.event(1, 1);
      f.event(3, 3); // Snapshot callback disposes during gap handling.
      await tester.pump();
      expect(f.sockets.single.closes, 1);
      final failing = FakeRealtimeSocket()..failSend = true;
      final other = await setup(factory: (_) async => failing);
      await other.subscribe(tester);
      expect(failing.closes, 1);
      other.client.dispose();
    },
  );

  testWidgets(
    'stale or missing subscription acknowledgements cannot authorize a channel',
    (tester) async {
      final f = await setup();
      final sub = await f.subscribe(tester);
      f.sockets.single.emit({'type': 'ready'});
      await tester.pump();
      f.sockets.single.emit({
        'type': 'subscribed',
        'channel': 'live:stream_1',
        'request_id': 'old',
      });
      f.sockets.single.emit({'type': 'subscribed', 'channel': 'live:stream_1'});
      await tester.pump();
      expect(sub.active, isFalse);
      f.sockets.single.accept();
      await tester.pump();
      f.sockets.single.emit({'type': 'subscribed', 'channel': 'live:stream_1'});
      await tester.pump();
      expect(f.resyncs, 1);
      f.client.dispose();
    },
  );

  testWidgets(
    'origin changed during pending upgrade cannot receive an auth token',
    (tester) async {
      final pending = Completer<RealtimeSocket>();
      final socket = FakeRealtimeSocket();
      final f = await setup(factory: (_) => pending.future);
      await f.subscribe(tester);
      f.business.origins.current = Uri.parse('https://other.example.test');
      pending.complete(socket);
      await tester.pump();
      expect(socket.sent, isEmpty);
      expect(socket.closes, 1);
      f.client.dispose();
    },
  );

  testWidgets('invalid route/channel never opens a socket', (tester) async {
    for (final origin in [
      'http://im.example.test',
      'https://user:secret@im.example.test',
      'https://im.example.test:444',
      'https://im.example.test/?token=secret',
      'https://im.example.test/other',
    ]) {
      final f = await setup();
      f.business.origins.current = Uri.parse(origin);
      expect(
        () => f.client.subscribeLive(
          'bad/stream',
          onEvent: (_) {},
          onResync: () {},
        ),
        throwsFormatException,
      );
      await f.subscribe(tester);
      expect(f.urls, isEmpty);
      f.client.dispose();
    }
  });

  testWidgets(
    'default transport disables upgrade redirects before any auth frame',
    (tester) async {
      final fixture = ApiFixture((_) => ok());
      await fixture.vault.save(session());
      final transport = RedirectHttpClient();
      await HttpOverrides.runZoned(() async {
        final client = SystemRealtimeClient(api: fixture.api);
        await client.subscribeLive(
          'stream_1',
          onEvent: (_) {},
          onResync: () {},
        );
        await tester.pump();
        final upgrade = transport.urls.single;
        expect(upgrade.scheme, 'https');
        expect(upgrade.host, 'im.example.test');
        expect(upgrade.port, 443);
        expect(upgrade.path, '/realtime/ws');
        expect(upgrade.query, isEmpty);
        expect(upgrade.userInfo, isEmpty);
        expect(transport.request.followRedirects, isFalse);
        expect(transport.closed, isTrue);
        expect(client.connected, isFalse);
        client.dispose();
      }, createHttpClient: (_) => transport);
    },
  );

  testWidgets(
    'same-login token refresh reauthenticates instead of stranding a forbidden subscription',
    (tester) async {
      final f = await setup();
      final sub = await f.subscribe(tester);
      await f.ready(tester);
      final generation = f.business.vault.generation;
      await f.business.vault.save(session(token: 'renewed-token'));
      expect(f.business.vault.generation, generation);
      expect(f.client.connected, isFalse);
      f.sockets.single.emit({
        'type': 'error',
        'code': 'forbidden',
        'channel': 'live:stream_1',
      });
      await tester.pump();
      expect(f.sockets.single.closes, 1);
      await tester.pump(const Duration(milliseconds: 10));
      expect(f.sockets.last.frames('auth').single['token'], 'renewed-token');
      await f.ready(tester);
      expect(sub.active, isTrue);
      expect(f.resyncs, 2);
      f.client.dispose();
    },
  );

  testWidgets(
    'idle token refresh is detected by heartbeat without a server error',
    (tester) async {
      final f = await setup();
      await f.subscribe(tester);
      await f.ready(tester);
      await f.business.vault.save(session(token: 'renewed-token'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 10));
      expect(f.sockets.length, 2);
      expect(f.sockets.last.frames('auth').single['token'], 'renewed-token');
      f.client.dispose();
    },
  );
}
