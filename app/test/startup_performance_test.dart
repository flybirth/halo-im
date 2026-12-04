import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/runtime_origins.dart';
import 'package:linkx_flutter/core/session_vault.dart';
import 'package:linkx_flutter/theme.dart';

import 'support/fakes.dart';

void main() {
  test('startup consumes route probe config once, without a second round trip', () async {
    final adapter = FakeAdapter((request) {
      if (request.uri.path.endsWith('.json')) {
        return reply({
          'domains': ['https://first.example.test'],
        });
      }
      expect(request.headers.containsKey('Authorization'), isFalse);
      return ok({'live_enabled': 0});
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final store = MemoryStore();
    final origins = RuntimeOrigins(
      documentUrl: 'https://config.example.test/routes.json',
      dio: dio,
      store: store,
    );
    final api = BusinessApi(
      dio: dio,
      origins: origins,
      vault: SessionVault(store),
      platformId: 2,
    );
    expect(await api.loadAppConfig(), {'live_enabled': 0});
    expect(
      adapter.requests.where((r) => r.uri.path == '/front/api/app_config'),
      hasLength(1),
    );
    // Explicit later reloads must fetch current policy, not cache indefinitely.
    expect(await api.loadAppConfig(), {'live_enabled': 0});
    expect(
      adapter.requests.where((r) => r.uri.path == '/front/api/app_config'),
      hasLength(2),
    );
    dio.close();
  });

  test('route changes discard the previous public config response', () async {
    final adapter = FakeAdapter(
      (request) => request.uri.path.endsWith('.json')
          ? reply({
              'domains': ['https://first.example.test'],
            })
          : ok({'source': request.uri.host}),
    );
    final dio = Dio()..httpClientAdapter = adapter;
    final store = MemoryStore();
    final origins = RuntimeOrigins(
      documentUrl: 'https://config.example.test/routes.json',
      dio: dio,
      store: store,
    );
    await origins.initialize();
    origins.current = Uri.parse('https://second.example.test');
    final api = BusinessApi(
      dio: dio,
      origins: origins,
      vault: SessionVault(store),
      platformId: 2,
    );
    expect(await api.loadAppConfig(), {'source': 'second.example.test'});
    expect(origins.takeInitialAppConfig(), isNull);
    dio.close();
  });

  test('theme is shared instead of rebuilt on application notifications', () {
    expect(identical(LinkxTheme.light, LinkxTheme.light), isTrue);
  });
}
