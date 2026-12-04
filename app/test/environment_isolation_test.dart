import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/app_environment.dart';
import 'package:linkx_flutter/core/bundled_runtime_origins.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/runtime_origins.dart';
import 'package:linkx_flutter/core/session_vault.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final testEnvironment = AppEnvironment.fromDefines(
    name: 'test',
    testOrigin: 'https://test.linkx.buzz',
  );

  test('production defaults preserve the existing storage identity', () {
    final store = MemoryStore();
    final environment = AppEnvironment.fromDefines(
      name: 'production',
      testOrigin: '',
    );
    expect(environment.isTest, false);
    expect(identical(environment.scopedStore(store), store), true);
  });

  test('Flutter Web stays on its page origin after route reset', () async {
    final page = Uri.parse('https://web.example.test');
    final adapter = FakeAdapter(
      (_) => throw StateError('Web must use its page origin'),
    );
    final origins = RuntimeOrigins(
      documentUrl: 'https://config.example.test/ga.json',
      dio: Dio()..httpClientAdapter = adapter,
      store: MemoryStore(),
      webOrigin: page,
    );
    expect(await origins.initialize(), page);
    origins.forgetSelection();
    expect(await origins.initialize(), page);
    expect(origins.websocket, Uri.parse('wss://web.example.test/ws'));
    expect(adapter.requests, isEmpty);
  });

  test('unknown and mixed build environments fail closed', () {
    for (final name in ['', 'TEST', 'staging', 'production']) {
      expect(
        () => AppEnvironment.fromDefines(
          name: name,
          testOrigin: 'https://test.linkx.buzz',
        ),
        throwsFormatException,
      );
    }
    for (final origin in [
      '',
      'https://linkx.buzz',
      'https://imcdn11.iesdtpd.cn',
      'http://test.linkx.buzz',
      'https://test.linkx.buzz.attacker.test',
      'https://user@test.linkx.buzz',
      'https://test.linkx.buzz:8443',
      'https://test.linkx.buzz/?route=production',
    ]) {
      expect(
        () => AppEnvironment.fromDefines(name: 'test', testOrigin: origin),
        throwsFormatException,
      );
    }
  });

  test('test storage does not load or delete production credentials', () async {
    final store = MemoryStore();
    store.values['linkx_flutter_session_v1'] = jsonEncode(
      session(token: 'production-token').data,
    );
    store.values['linkx_flutter_installation'] = 'production-installation';
    store.values['browser_recent_user-a'] = '["production-history"]';
    final vault = SessionVault(testEnvironment.scopedStore(store));
    await vault.load();
    expect(vault.session, isNull);
    expect(vault.deviceId, isNot('production-installation'));
    expect(await vault.store.read('browser_recent_user-a'), isNull);
    await vault.save(session(token: 'test-token'));
    final restored = SessionVault(testEnvironment.scopedStore(store));
    await restored.load();
    expect(restored.session?.token, 'test-token');
    expect(restored.deviceId, vault.deviceId);
    await restored.clear();
    expect(
      store.values['linkx_flutter_session_v1'],
      contains('production-token'),
    );
    expect(
      store.values['linkx_flutter_installation'],
      'production-installation',
    );
    expect(
      store.values['browser_recent_user-a'],
      contains('production-history'),
    );
  });

  test(
    'test routing ignores documents and all cached production lines',
    () async {
      final store = MemoryStore();
      store.values['linkx_selected_origin'] = 'https://linkx.buzz';
      const document = 'https://config.example.test/production.json';
      store.values['linkx_origins:$document'] = '["https://linkx.buzz"]';
      final adapter = FakeAdapter(
        (_) => throw StateError('No network expected'),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final origins = RuntimeOrigins(
        documentUrl: document,
        dio: dio,
        store: store,
        environment: testEnvironment,
        bundledOrigins: BundledRuntimeOrigins.production,
      );
      expect(await origins.initialize(), Uri.parse('https://test.linkx.buzz'));
      expect(origins.origins, [Uri.parse('https://test.linkx.buzz')]);
      expect(origins.websocket, Uri.parse('wss://test.linkx.buzz/ws'));
      expect(adapter.requests, isEmpty);
      expect(store.values['linkx_selected_origin'], 'https://linkx.buzz');
    },
  );

  test('a wrong preselected test origin cannot bypass the allowlist', () {
    final origins = RuntimeOrigins(
      documentUrl: '',
      dio: Dio(),
      store: MemoryStore(),
      environment: testEnvironment,
    )..current = Uri.parse('https://linkx.buzz');
    expect(() => origins.api, throwsA(isA<ApiError>()));
    expect(() => origins.initialize(), throwsA(isA<ApiError>()));
  });

  test('test startup cannot refresh a saved production session', () async {
    final store = MemoryStore();
    store.values['linkx_flutter_session_v1'] = jsonEncode(
      session(token: 'production-token').data,
    );
    final scoped = testEnvironment.scopedStore(store);
    final adapter = FakeAdapter((request) {
      expect(request.uri.host, 'test.linkx.buzz');
      expect(request.uri.path, '/front/api/app_config');
      expect(request.headers['Authorization'], isNull);
      expect(request.data.toString(), isNot(contains('refresh-token')));
      return ok({});
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final origins = RuntimeOrigins(
      documentUrl: '',
      dio: dio,
      store: scoped,
      environment: testEnvironment,
    );
    final vault = SessionVault(scoped);
    final app = AppController(
      api: BusinessApi(dio: dio, origins: origins, vault: vault, platformId: 2),
      vault: vault,
      im: OpenImService(origins, 2),
      pushFactory: (app) => PushController(app, android: false, ios: false),
    );
    await app.initialize();
    expect(app.authenticated, false);
    expect(vault.session, isNull);
    expect(adapter.requests, hasLength(1));
    expect(
      store.values['linkx_flutter_session_v1'],
      contains('production-token'),
    );
  });

  test('test push allows the test WSS host but no production redirect', () {
    expect(
      testEnvironment.allowsPushGateway(
        Uri.parse('wss://test.linkx.buzz/android-push/ws'),
      ),
      true,
    );
    for (final gateway in [
      'wss://linkx.buzz/android-push/ws',
      'wss://imcdn11.iesdtpd.cn/android-push/ws',
      'wss://test.linkx.buzz.attacker.test/ws',
      'wss://user@test.linkx.buzz/ws',
      'wss://test.linkx.buzz:8443/ws',
      'wss://test.linkx.buzz/ws?redirect=production',
      'wss://test.linkx.buzz/ws#production',
      'ws://test.linkx.buzz/ws',
    ]) {
      expect(testEnvironment.allowsPushGateway(Uri.parse(gateway)), false);
    }
  });

  for (final gateway in [
    'wss://linkx.buzz/android-push/ws',
    'wss://test.linkx.buzz/android-push/ws',
  ]) {
    test('test native push configuration is confined: $gateway', () async {
      const channel = MethodChannel('test/environment-push');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'status'
            ? {'state': 'disabled', 'notification_permission': true}
            : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = testEnvironment.scopedStore(MemoryStore());
      final vault = SessionVault(store)..deviceId = 'test-device';
      await vault.save(session(token: 'test-token'));
      final dio = Dio();
      final adapter = FakeAdapter((request) {
        expect(request.uri.host, 'test.linkx.buzz');
        expect(request.headers['Authorization'], 'Bearer test-token');
        return ok({'ws_url': gateway, 'token': 'test-push-token'});
      });
      dio.httpClientAdapter = adapter;
      final origins = RuntimeOrigins(
        documentUrl: '',
        dio: dio,
        store: store,
        environment: testEnvironment,
      );
      final app = AppController(
        api: BusinessApi(
          dio: dio,
          origins: origins,
          vault: vault,
          platformId: 2,
        ),
        vault: vault,
        im: OpenImService(origins, 2)..userId = 'user-a',
      )..authenticated = true;
      final push = PushController(
        app,
        channel: channel,
        android: true,
        ios: false,
      );
      await push.sync();
      final configured = calls.where((call) => call.method == 'configure');
      if (gateway.contains('wss://test.')) {
        expect(configured.single.arguments['gateway'], gateway);
        expect(push.error, isEmpty);
      } else {
        expect(configured, isEmpty);
        expect(push.error, isNotEmpty);
      }
      await push.stop();
    });
  }
}
