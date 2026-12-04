import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/runtime_origins.dart';
import 'package:linkx_flutter/core/session_vault.dart';

import 'support/fakes.dart';

void main() {
  group('Published origins', () {
    test(
      'accepts legacy document shapes; deduplicates, rejects unsafe origins',
      () {
        expect(
          RuntimeOrigins.parse({
            'domains': [
              'https://IM.example.test/',
              {'domain': 'https://im.example.test'},
              'http://im.example.test',
              'https://user:secret@im.example.test',
              'https://im.example.test:8443',
              'https://im.example.test/path',
              'https://im.example.test?redirect=1',
              'https://im.example.test/#x',
              'https://bad_label.example.test',
              'https://-bad.example.test',
              {'domain': 42},
            ],
          }),
          [Uri.parse('https://im.example.test')],
        );
        expect(RuntimeOrigins.parse('["https://a.example.test"]'), [
          Uri.parse('https://a.example.test'),
        ]);
      },
    );

    test(
      'empty configuration fails closed without a production fallback',
      () async {
        final dio = Dio()
          ..httpClientAdapter = FakeAdapter(
            (_) => throw StateError('No request expected'),
          );
        final origins = RuntimeOrigins(
          documentUrl: '',
          dio: dio,
          store: MemoryStore(),
        );
        await expectLater(origins.initialize(), throwsA(isA<ApiError>()));
        expect(origins.current, isNull);
      },
    );

    test(
      'removed cached origin is not reused when a new document is available',
      () async {
        final store = MemoryStore();
        store.values['linkx_selected_origin'] = 'https://removed.example.test';
        final adapter = FakeAdapter(
          (options) => options.uri.path.endsWith('.json')
              ? reply({
                  'domains': ['https://new.example.test'],
                })
              : ok({}),
        );
        final origins = RuntimeOrigins(
          documentUrl: 'https://config.example.test/route.json',
          dio: Dio()..httpClientAdapter = adapter,
          store: store,
        );
        expect(
          await origins.initialize(),
          Uri.parse('https://new.example.test'),
        );
        expect(
          adapter.requests.any((r) => r.uri.host == 'removed.example.test'),
          isFalse,
        );
        expect(origins.websocket.toString(), 'wss://new.example.test/ws');
      },
    );

    test(
      'malformed current document cannot silently restore stale cached domains',
      () async {
        final store = MemoryStore();
        const url = 'https://config.example.test/route.json';
        store.values['linkx_origins:$url'] = '["https://old.example.test"]';
        final origins = RuntimeOrigins(
          documentUrl: url,
          dio: Dio()
            ..httpClientAdapter = FakeAdapter((_) => reply({'domains': []})),
          store: store,
        );
        await expectLater(origins.initialize(), throwsA(isA<ApiError>()));
        expect(origins.current, isNull);
      },
    );

    test(
      'lines that refuse the probe are not selected or remembered',
      () async {
        final store = MemoryStore();
        final adapter = FakeAdapter((options) {
          expect(options.headers.containsKey('Authorization'), isFalse);
          if (options.uri.path.endsWith('.json')) {
            return reply({
              'domains': [
                'https://dead.example.test',
                'https://other.example.test',
              ],
            });
          }
          return reply({'code': 5, 'msg': 'closed'});
        });
        final origins = RuntimeOrigins(
          documentUrl: 'https://config.example.test/route.json',
          dio: Dio()..httpClientAdapter = adapter,
          store: store,
        );
        await expectLater(
          origins.initialize(),
          throwsA(
            isA<ApiError>().having(
              (error) => error.retryable,
              'retryable',
              isTrue,
            ),
          ),
        );
        expect(origins.current, isNull);
        expect(origins.origins, isEmpty);
        expect(store.values.containsKey('linkx_selected_origin'), isFalse);
        await expectLater(origins.initialize(), throwsA(isA<ApiError>()));
        expect(
          adapter.requests.where((r) => r.uri.path.endsWith('.json')),
          hasLength(2),
        );
      },
    );

    test('a line that never answers is not selected', () async {
      final silent = Completer<ResponseBody>();
      final store = MemoryStore();
      final origins = RuntimeOrigins(
        documentUrl: 'https://config.example.test/route.json',
        probeLimit: const Duration(milliseconds: 50),
        dio: Dio()
          ..httpClientAdapter = FakeAdapter((options) {
            expect(options.headers.containsKey('Authorization'), isFalse);
            if (options.uri.path.endsWith('.json')) {
              return reply({
                'domains': ['https://silent.example.test'],
              });
            }
            return silent.future;
          }),
        store: store,
      );
      await expectLater(
        origins.initialize(),
        throwsA(
          isA<ApiError>().having(
            (error) => error.retryable,
            'retryable',
            isTrue,
          ),
        ),
      );
      expect(origins.current, isNull);
      expect(store.values.containsKey('linkx_selected_origin'), isFalse);
      silent.complete(ok({}));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    test('a corrupt saved list falls through to the packaged lines', () async {
      const url = 'https://config.example.test/route.json';
      final store = MemoryStore();
      store.values['linkx_origins:$url'] = 'not-json';
      final origins = RuntimeOrigins(
        documentUrl: url,
        bundledOrigins: [Uri.parse('https://bundled.example.test')],
        dio: Dio()
          ..httpClientAdapter = FakeAdapter((options) {
            if (options.uri.host == 'config.example.test') {
              throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              );
            }
            expect(options.uri.host, 'bundled.example.test');
            expect(options.headers.containsKey('Authorization'), isFalse);
            return ok({});
          }),
        store: store,
      );
      expect(
        await origins.initialize(),
        Uri.parse('https://bundled.example.test'),
      );
    });

    test('a storage failure does not discard a line that answered', () async {
      final store = MemoryStore()
        ..beforeWrite = () async {
          throw StateError('disk full');
        };
      final origins = RuntimeOrigins(
        documentUrl: 'https://config.example.test/route.json',
        dio: Dio()
          ..httpClientAdapter = FakeAdapter(
            (options) => options.uri.path.endsWith('.json')
                ? reply({
                    'domains': ['https://good.example.test'],
                  })
                : ok({}),
          ),
        store: store,
      );
      expect(
        await origins.initialize(),
        Uri.parse('https://good.example.test'),
      );
      expect(origins.current, Uri.parse('https://good.example.test'));
      expect(store.values.containsKey('linkx_selected_origin'), isFalse);
    });

    test('a slow line document does not block the saved lines', () async {
      const url = 'https://config.example.test/route.json';
      final store = MemoryStore();
      store.values['linkx_origins:$url'] = '["https://saved.example.test"]';
      final document = Completer<ResponseBody>();
      final origins = RuntimeOrigins(
        documentUrl: url,
        documentHeadStart: const Duration(milliseconds: 20),
        documentTimeout: const Duration(seconds: 5),
        dio: Dio()
          ..httpClientAdapter = FakeAdapter((options) {
            expect(options.headers.containsKey('Authorization'), isFalse);
            if (options.uri.host == 'config.example.test') {
              return document.future;
            }
            expect(options.uri.host, 'saved.example.test');
            return ok({});
          }),
        store: store,
      );
      expect(
        await origins.initialize().timeout(const Duration(seconds: 1)),
        Uri.parse('https://saved.example.test'),
      );
      document.complete(
        reply({
          'domains': ['https://fresh.example.test'],
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(origins.current, Uri.parse('https://saved.example.test'));
      expect(
        store.values['linkx_origins:$url'],
        contains('fresh.example.test'),
      );
    });

    test('overlapping line selection shares one probe', () async {
      var probes = 0;
      final gate = Completer<void>();
      final origins = RuntimeOrigins(
        documentUrl: 'https://config.example.test/route.json',
        dio: Dio()
          ..httpClientAdapter = FakeAdapter((options) async {
            if (options.uri.path.endsWith('.json')) {
              return reply({
                'domains': ['https://im.example.test'],
              });
            }
            probes++;
            await gate.future;
            return ok({});
          }),
        store: MemoryStore(),
      );
      final first = origins.initialize();
      final second = origins.initialize();
      for (var i = 0; i < 20 && probes == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(probes, 1);
      gate.complete();
      final selected = Uri.parse('https://im.example.test');
      expect(await first, selected);
      expect(await second, selected);
      expect(probes, 1);
    });

    test('network failure uses only the same document cache', () async {
      const url = 'https://config.example.test/route.json';
      final store = MemoryStore();
      store.values['linkx_origins:$url'] = '["https://saved.example.test"]';
      final origins = RuntimeOrigins(
        documentUrl: url,
        store: store,
        dio: Dio()
          ..httpClientAdapter = FakeAdapter((options) {
            if (options.uri.path.endsWith('.json')) {
              throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              );
            }
            return ok({});
          }),
      );
      expect(
        await origins.initialize(),
        Uri.parse('https://saved.example.test'),
      );
    });

    test('rewrites only known first-party media; rejects insecure links', () {
      final origins = ApiFixture((_) => ok()).origins;
      expect(
        origins.mediaUrl('/uploads/a.jpg'),
        'https://im.example.test/uploads/a.jpg',
      );
      expect(
        origins.mediaUrl('https://cdn.example.test/uploads/a.jpg'),
        'https://cdn.example.test/uploads/a.jpg',
      );
      expect(origins.mediaUrl('http://cdn.example.test/a.jpg'), '');
      expect(origins.mediaUrl('javascript:alert(1)'), '');
    });
  });

  group('Session and backend compatibility', () {
    test('business bearer, query and existing refresh payload remain distinct from IM token', () async {
      final fixture = ApiFixture((options) {
        if (options.path.endsWith('/auth/refresh')) {
          expect(options.headers.containsKey('Authorization'), isFalse);
          expect(options.data, {
            'refresh_token': 'refresh-token',
            'platform_id': 2,
            'device_id': 'installation-test',
            'force_im_token': false,
          });
          return ok({'token': 'renewed-token'});
        }
        expect(options.queryParameters, {'keyword': '中文', 'page': 1});
        if (options.headers['Authorization'] == 'Bearer business-token') {
          return reply({'code': 401, 'msg': 'expired'});
        }
        expect(options.headers['Authorization'], 'Bearer renewed-token');
        return ok({'data': []});
      });
      await fixture.vault.save(session());
      expect(
        await fixture.api.get('/front/api/user/search', {
          'keyword': '中文',
          'page': 1,
        }),
        {'data': []},
      );
      expect(fixture.vault.session!.imToken, 'im-token');
      expect(fixture.adapter.requests.length, 3);
    });

    test('concurrent HTTP 401 responses share one refresh', () async {
      var refreshed = 0;
      final fixture = ApiFixture((options) async {
        if (options.path.endsWith('/auth/refresh')) {
          refreshed++;
          await Future<void>.delayed(const Duration(milliseconds: 15));
          return ok({'token': 'new-token'});
        }
        return options.headers['Authorization'] == 'Bearer business-token'
            ? reply({}, status: 401)
            : ok('success');
      });
      await fixture.vault.save(session());
      expect(
        await Future.wait(
          List.generate(6, (_) => fixture.api.get('/front/api/profile')),
        ),
        List.filled(6, 'success'),
      );
      expect(refreshed, 1);
    });

    test(
      'HTTP 503 refresh does not delete usable renewable credentials',
      () async {
        final fixture = ApiFixture(
          (r) => r.path.endsWith('/auth/refresh')
              ? reply({}, status: 503)
              : reply({}, status: 401),
        );
        await fixture.vault.save(session());
        await expectLater(
          fixture.api.get('/front/api/profile'),
          throwsA(isA<ApiError>()),
        );
        expect(fixture.vault.session!.refreshToken, 'refresh-token');
        expect(fixture.adapter.requests.length, 2);
      },
    );

    test('invalid refresh expires local session exactly once', () async {
      var expired = 0;
      final fixture = ApiFixture((_) => reply({}, status: 401));
      fixture.api.onSessionExpired = () => expired++;
      await fixture.vault.save(session());
      await expectLater(
        fixture.api.get('/front/api/profile'),
        throwsA(isA<ApiError>()),
      );
      expect(fixture.vault.session, isNull);
      expect(expired, 1);
      expect(fixture.adapter.requests.length, 2);
    });

    test('unauthorized replay cannot recurse indefinitely', () async {
      final fixture = ApiFixture(
        (r) => r.path.endsWith('/auth/refresh')
            ? ok({'token': 'new-token'})
            : reply({}, status: 401),
      );
      await fixture.vault.save(session());
      await expectLater(
        fixture.api.get('/front/api/profile'),
        throwsA(isA<ApiError>()),
      );
      expect(fixture.adapter.requests.length, 3);
    });

    test(
      'truncated JSON is friendly and does not trigger refresh/logout',
      () async {
        final fixture = ApiFixture(
          (_) => ResponseBody.fromString('{"code":0,"data":', 200),
        );
        await fixture.vault.save(session());
        await expectLater(
          fixture.api.get('/front/api/profile'),
          throwsA(
            isA<ApiError>().having(
              (e) => e.message,
              'message',
              contains('不完整'),
            ),
          ),
        );
        expect(fixture.vault.session, isNotNull);
        expect(fixture.adapter.requests.length, 1);
      },
    );

    test(
      'network failure does not replay a possibly accepted mutation',
      () async {
        final fixture = ApiFixture(
          (options) => throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
          ),
        );
        await fixture.vault.save(session());
        await expectLater(
          fixture.api.post('/front/api/feedback', {'content': 'test'}),
          throwsA(isA<ApiError>()),
        );
        expect(fixture.adapter.requests.length, 1);
        expect(fixture.vault.session, isNotNull);
      },
    );

    test(
      'logout while refresh is pending cannot restore the old account',
      () async {
        final started = Completer<void>();
        final response = Completer<ResponseBody>();
        final fixture = ApiFixture((_) {
          started.complete();
          return response.future;
        });
        await fixture.vault.save(session());
        final pending = fixture.api.refresh();
        final assertion = expectLater(pending, throwsA(isA<ApiError>()));
        await started.future;
        await fixture.vault.clear();
        response.complete(ok({'token': 'late-token'}));
        await assertion;
        expect(fixture.vault.session, isNull);
      },
    );

    test(
      'logout during keystore write removes credentials after that write',
      () async {
        final store = MemoryStore();
        final started = Completer<void>();
        final release = Completer<void>();
        store.beforeWrite = () {
          started.complete();
          return release.future;
        };
        final vault = SessionVault(store);
        final saving = vault.save(session());
        await started.future;
        final clearing = vault.clear();
        release.complete();
        await Future.wait([saving, clearing]);
        expect(vault.session, isNull);
        expect(store.values, isEmpty);
      },
    );

    test('secure session round-trip retains installation but not credentials after logout', () async {
      final store = MemoryStore();
      final vault = SessionVault(store);
      await vault.load();
      final installation = vault.deviceId;
      expect(installation, startsWith('linkx_'));
      await vault.save(session());
      final restored = SessionVault(store);
      await restored.load();
      expect(restored.deviceId, installation);
      expect(restored.session!.userId, 'user-a');
      expect(restored.session!.profile.containsKey('token'), isFalse);
      await restored.clear();
      expect(store.values.length, 1);
      expect(store.values.values.single, installation);
    });

    test('decoder rejects non-envelope JSON and HTTP gateway pages', () {
      for (final body in ['null', '[]', '{}', '<html>Bad gateway</html>']) {
        expect(
          () => BusinessApi.decode(
            Response(
              data: body,
              statusCode: 200,
              requestOptions: RequestOptions(),
            ),
          ),
          throwsA(isA<ApiError>()),
        );
      }
      expect(
        () => BusinessApi.decode(
          Response(
            data: jsonEncode({'code': 0}),
            statusCode: 502,
            requestOptions: RequestOptions(),
          ),
        ),
        throwsA(isA<ApiError>()),
      );
    });

    test(
      'rejects external or traversal API routes before sending credentials',
      () async {
        final fixture = ApiFixture((_) => ok());
        for (final route in [
          'https://other.test/front/api/login',
          '/front/api/../logout',
          '/front/api/profile?x=1',
        ]) {
          await expectLater(fixture.api.get(route), throwsArgumentError);
        }
        expect(fixture.adapter.requests, isEmpty);
      },
    );
  });
}
