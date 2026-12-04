import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/session_vault.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';

import 'support/fakes.dart';

/// Native SDK futures deliberately remain pending in these tests. A generation
/// check alone cannot cancel their late side effects on the singleton SDK.
class ControlledIm extends OpenImService {
  ControlledIm(ApiFixture fixture) : super(fixture.origins, 2);

  Future<void> Function(AuthSession)? beforeConnect;
  Future<void> Function(bool preserveSession)? beforeDisconnect;
  final operations = <String>[];
  int activeOperations = 0, maxConcurrentOperations = 0;
  int _accountGeneration = 0;

  @override
  int get sessionEpoch => _accountGeneration;

  void _enter(String operation) {
    operations.add(operation);
    activeOperations++;
    if (activeOperations > maxConcurrentOperations) {
      maxConcurrentOperations = activeOperations;
    }
  }

  @override
  Future<void> connect(AuthSession session) async {
    _enter('connect:${session.userId}');
    try {
      await beforeConnect?.call(session);
      userId = session.userId;
      ready = true;
      operations.add('connected:$userId');
    } finally {
      activeOperations--;
    }
  }

  @override
  Future<void> disconnect({bool preserveSession = false}) async {
    _enter('disconnect:$preserveSession');
    try {
      await beforeDisconnect?.call(preserveSession);
      if (!preserveSession) _accountGeneration++;
      userId = '';
      ready = false;
      operations.add('disconnected:$preserveSession');
    } finally {
      activeOperations--;
    }
  }
}

class AccountFixture {
  AccountFixture(Handler handler, {bool nativePush = false})
    : api = ApiFixture(handler) {
    im = ControlledIm(api);
    app = AppController(
      api: api.api,
      vault: api.vault,
      im: im,
      pushFactory: nativePush
          ? (app) => PushController(
              app,
              channel: const MethodChannel('test/account-push'),
              android: true,
              ios: false,
            )
          : null,
    )..initializing = false;
  }

  final ApiFixture api;
  late final ControlledIm im;
  late final AppController app;

  Future<void> activate() async {
    await api.vault.save(session());
    im
      ..userId = 'user-a'
      ..ready = true;
    app.authenticated = true;
  }

  Future<void> dispose() async {
    await app.push.stop();
    await app.nativeCalls.stop();
    await app.callAudio.stop();
    app.calls.dispose();
    app.nativeCalls.dispose();
    app.dispose();
    im.dispose();
    api.dio.close();
  }
}

Future<void> eventually(bool Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('Expected asynchronous account operation did not finish');
}

Future<void> drain() async {
  for (var i = 0; i < 15; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pushChannel = MethodChannel('test/account-push');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final pushCalls = <MethodCall>[];
  var failStop = false;
  setUp(() {
    failStop = false;
    pushCalls.clear();
    messenger.setMockMethodCallHandler(pushChannel, (call) async {
      pushCalls.add(call);
      if (call.method == 'stop' && failStop) {
        throw PlatformException(code: 'stop_failed');
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(pushChannel, null));

  test(
    'offline logout always clears local credentials and native session',
    () async {
      final fixture = AccountFixture((request) {
        expect(request.uri.path, '/front/api/logout');
        expect(request.headers['Authorization'], 'Bearer business-token');
        return reply({'error': 'upstream unavailable'}, status: 502);
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      final generation = fixture.api.vault.generation;

      await fixture.app.logout();

      expect(fixture.app.authenticated, isFalse);
      expect(fixture.app.busy, isFalse);
      expect(fixture.api.vault.session, isNull);
      expect(fixture.api.vault.generation, greaterThan(generation));
      expect(fixture.api.store.values['linkx_flutter_session_v1'], isNull);
      expect(fixture.im.ready, isFalse);
      expect(fixture.im.userId, isEmpty);
      expect(fixture.im.operations, ['disconnect:false', 'disconnected:false']);
      expect(fixture.app.error, contains('已在本机退出登录'));
      expect(fixture.api.adapter.requests, hasLength(1));
    },
  );

  test('logout does not refresh expired credentials merely to exit', () async {
    final fixture = AccountFixture((request) {
      expect(request.uri.path, '/front/api/logout');
      return reply({'code': 401, 'msg': 'expired'}, status: 401);
    });
    addTearDown(fixture.dispose);
    await fixture.activate();

    await fixture.app.logout();

    expect(fixture.app.authenticated, isFalse);
    expect(fixture.api.vault.session, isNull);
    expect(fixture.api.adapter.requests, hasLength(1));
  });

  test(
    'late old refresh cannot reconnect or show errors after a new login',
    () async {
      final refresh = Completer<ResponseBody>();
      final fixture = AccountFixture((request) {
        return switch (request.uri.path) {
          '/front/api/auth/refresh' => refresh.future,
          '/front/api/login' => ok(
            session(user: 'user-b', token: 'token-b').data,
          ),
          _ => ok(),
        };
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      fixture.im.onTokenExpired!();
      await eventually(() => fixture.api.adapter.requests.isNotEmpty);

      await fixture.app.logout();
      await fixture.app.authenticate({'account': 'b', 'password': 'test-only'});
      final operations = List<String>.of(fixture.im.operations);
      refresh.complete(ok(session(token: 'late-token-a').data));
      await drain();

      expect(fixture.app.authenticated, isTrue);
      expect(fixture.api.vault.session?.userId, 'user-b');
      expect(fixture.im.userId, 'user-b');
      expect(fixture.im.ready, isTrue);
      expect(fixture.im.operations, operations);
      expect(fixture.app.error, isNull);
    },
  );

  test(
    'late unauthorized repair cannot expire the newly logged-in account',
    () async {
      final refresh = Completer<ResponseBody>();
      final fixture = AccountFixture((request) {
        return switch (request.uri.path) {
          '/front/api/auth/refresh' => refresh.future,
          '/front/api/login' => ok(session(user: 'user-b').data),
          _ => ok(),
        };
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      fixture.im.onTokenExpired!();
      await eventually(() => fixture.api.adapter.requests.isNotEmpty);
      await fixture.app.logout();
      await fixture.app.authenticate({'account': 'b'});
      final generation = fixture.api.vault.generation;

      refresh.complete(reply({'code': 401, 'msg': 'expired'}, status: 401));
      await drain();

      expect(fixture.api.vault.generation, generation);
      expect(fixture.api.vault.session?.userId, 'user-b');
      expect(fixture.app.authenticated, isTrue);
      expect(fixture.im.userId, 'user-b');
      expect(fixture.app.error, isNull);
    },
  );

  test(
    'logout waits for pending repair disconnect and prevents its reconnect',
    () async {
      final disconnected = Completer<void>();
      final fixture = AccountFixture((request) {
        return switch (request.uri.path) {
          '/front/api/auth/refresh' => ok(session(token: 'renewed').data),
          '/front/api/login' => ok(session(user: 'user-b').data),
          _ => ok(),
        };
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      fixture.im.beforeDisconnect = (preserveSession) async {
        if (preserveSession) await disconnected.future;
      };
      fixture.im.onTokenExpired!();
      await eventually(() => fixture.im.operations.contains('disconnect:true'));
      var completed = false;
      final logout = fixture.app.logout().then((_) => completed = true);
      await drain();

      expect(fixture.app.authenticated, isFalse);
      expect(fixture.api.vault.session, isNull);
      expect(fixture.app.busy, isTrue);
      expect(completed, isFalse);
      expect(
        fixture.im.operations.where((s) => s.startsWith('connect:')),
        isEmpty,
      );
      disconnected.complete();
      await logout;
      await fixture.app.authenticate({'account': 'b'});

      expect(
        fixture.im.operations.where((s) => s == 'connect:user-a'),
        isEmpty,
      );
      expect(fixture.im.maxConcurrentOperations, 1);
      expect(fixture.im.userId, 'user-b');
      expect(fixture.app.authenticated, isTrue);
    },
  );

  test(
    'new login waits for expired account cleanup during pending native connect',
    () async {
      final connected = Completer<void>();
      final fixture = AccountFixture((request) {
        return switch (request.uri.path) {
          '/front/api/auth/refresh' => ok(session(token: 'renewed').data),
          '/front/api/login' => ok(session(user: 'user-b').data),
          _ => ok(),
        };
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      fixture.im.beforeConnect = (value) async {
        if (value.userId == 'user-a') await connected.future;
      };
      fixture.im.onTokenExpired!();
      await eventually(() => fixture.im.operations.contains('connect:user-a'));
      fixture.im.onKickedOffline!();
      fixture
          .im
          .onKickedOffline!(); // Duplicate expiry must not enqueue new cleanup.
      expect(fixture.api.vault.session, isNull);
      final login = fixture.app.authenticate({'account': 'b'});
      await drain();

      expect(fixture.app.busy, isTrue);
      expect(
        fixture.api.adapter.requests.any((r) => r.uri.path.endsWith('/login')),
        isFalse,
      );
      expect(fixture.im.operations.contains('connect:user-b'), isFalse);
      connected.complete();
      await login;

      expect(fixture.im.maxConcurrentOperations, 1);
      expect(fixture.im.userId, 'user-b');
      expect(fixture.im.ready, isTrue);
      expect(fixture.api.vault.session?.userId, 'user-b');
      expect(fixture.app.authenticated, isTrue);
      expect(fixture.app.error, isNull);
    },
  );

  test(
    'failed native cleanup is reported and must be retried before next login',
    () async {
      final fixture = AccountFixture((request) {
        return request.uri.path.endsWith('/login')
            ? ok(session(user: 'user-b').data)
            : ok();
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      fixture.im.beforeDisconnect = (_) async =>
          throw StateError('native failure');
      await fixture.app.logout();

      expect(fixture.api.vault.session, isNull);
      expect(fixture.app.authenticated, isFalse);
      expect(fixture.app.error, contains('本机连接清理失败'));
      await fixture.app.authenticate({'account': 'b'});
      expect(fixture.app.authenticated, isFalse);
      expect(fixture.im.operations.contains('connect:user-b'), isFalse);
      expect(fixture.app.error, isNotNull);
      expect(
        fixture.api.adapter.requests.any((r) => r.uri.path.endsWith('/login')),
        isFalse,
      );

      fixture.im.beforeDisconnect = null;
      await fixture.app.authenticate({'account': 'b'});
      expect(fixture.app.authenticated, isTrue);
      expect(fixture.im.userId, 'user-b');
      expect(fixture.app.error, isNull);
    },
  );

  test(
    'late API expiry callback does not clear a replacement account',
    () async {
      final fixture = AccountFixture((_) => ok());
      addTearDown(fixture.dispose);
      await fixture.activate();
      final generation = fixture.api.vault.generation;

      fixture.api.api.onSessionExpired!();
      await drain();

      expect(fixture.app.authenticated, isTrue);
      expect(fixture.api.vault.generation, generation);
      expect(fixture.im.operations, isEmpty);
    },
  );

  test(
    'same-account IM repair is single-flight and preserves chat generation',
    () async {
      final refresh = Completer<ResponseBody>();
      final fixture = AccountFixture((request) {
        expect(request.uri.path, '/front/api/auth/refresh');
        return refresh.future;
      });
      addTearDown(fixture.dispose);
      await fixture.activate();
      final generation = fixture.im.sessionEpoch;

      fixture.im.onTokenExpired!();
      fixture.im.onTokenExpired!();
      await eventually(() => fixture.api.adapter.requests.isNotEmpty);
      refresh.complete(ok(session(token: 'renewed').data));
      await eventually(
        () => fixture.im.operations.contains('connected:user-a'),
      );
      await drain();

      expect(fixture.api.adapter.requests, hasLength(1));
      expect(fixture.im.sessionEpoch, generation);
      expect(fixture.im.operations.first, 'disconnect:true');
      expect(fixture.app.authenticated, isTrue);
      expect(fixture.im.ready, isTrue);
      expect(fixture.app.error, isNull);
    },
  );

  test('late startup refresh cannot restore a session after logout', () async {
    final refresh = Completer<ResponseBody>();
    final fixture = AccountFixture((request) {
      return request.uri.path.endsWith('/auth/refresh')
          ? refresh.future
          : ok({});
    });
    addTearDown(fixture.dispose);
    await fixture.api.vault.save(session());
    final startup = fixture.app.initialize();
    await eventually(
      () => fixture.api.adapter.requests.any(
        (r) => r.uri.path.endsWith('/auth/refresh'),
      ),
    );

    await fixture.app.logout();
    refresh.complete(ok(session(token: 'too-late').data));
    await startup;

    expect(fixture.api.vault.session, isNull);
    expect(fixture.app.authenticated, isFalse);
    expect(fixture.app.initializing, isFalse);
    expect(
      fixture.im.operations.where((s) => s.startsWith('connect:')),
      isEmpty,
    );
    expect(fixture.app.error, isNull);
  });

  test(
    'cold login screen clears stale push before public network config',
    () async {
      final fixture = AccountFixture((_) {
        expect(pushCalls.single.method, 'stop');
        return reply({}, status: 502);
      }, nativePush: true);
      addTearDown(fixture.dispose);
      await fixture.app.initialize();
      expect(fixture.app.authenticated, isFalse);
      expect(pushCalls, hasLength(1));
    },
  );

  test(
    'restore transport failure stops push but preserves renewable credentials',
    () async {
      final fixture = AccountFixture(
        (request) => request.path.endsWith('/app_config')
            ? ok({})
            : reply({}, status: 502),
        nativePush: true,
      );
      addTearDown(fixture.dispose);
      await fixture.api.vault.save(session());
      await fixture.app.initialize();
      expect(fixture.app.authenticated, isFalse);
      expect(fixture.api.vault.session?.userId, 'user-a');
      expect(pushCalls.single.method, 'stop');
    },
  );

  test('valid restored session keeps native push registration', () async {
    final fixture = AccountFixture(
      (request) =>
          request.path.endsWith('/app_config') ? ok({}) : ok(session().data),
      nativePush: true,
    );
    addTearDown(fixture.dispose);
    await fixture.api.vault.save(session());
    await fixture.app.initialize();
    expect(fixture.app.authenticated, isTrue);
    expect(pushCalls, isEmpty);
  });

  test(
    'expired restore and kick stop native push without business unbind',
    () async {
      final fixture = AccountFixture(
        (request) => request.path.endsWith('/app_config')
            ? ok({})
            : reply({'code': 401}, status: 401),
        nativePush: true,
      );
      addTearDown(fixture.dispose);
      await fixture.api.vault.save(session());
      await fixture.app.initialize();
      expect(fixture.api.vault.session, isNull);
      expect(pushCalls.single.method, 'stop');
      expect(
        fixture.api.adapter.requests.any((r) => r.path.endsWith('/unbind')),
        isFalse,
      );
      await fixture.activate();
      fixture.im.onKickedOffline!();
      await eventually(() => fixture.im.userId.isEmpty);
      expect(pushCalls, hasLength(2));
    },
  );

  test(
    'native push stop failure blocks next account until cleanup succeeds',
    () async {
      final fixture = AccountFixture(
        (_) => ok(session(user: 'user-b').data),
        nativePush: true,
      );
      addTearDown(fixture.dispose);
      await fixture.activate();
      failStop = true;
      await fixture.app.logout();
      expect(fixture.app.error, contains('本机连接清理失败'));
      await fixture.app.authenticate({'account': 'b'});
      expect(fixture.app.authenticated, isFalse);
      expect(
        fixture.api.adapter.requests.any((r) => r.path.endsWith('/login')),
        isFalse,
      );
      failStop = false;
      await fixture.app.authenticate({'account': 'b'});
      expect(fixture.app.authenticated, isTrue);
    },
  );

  test('login is not sent when every line refuses', () async {
    final fixture = AccountFixture((request) {
      expect(request.headers.containsKey('Authorization'), isFalse);
      if (request.uri.path.endsWith('.json')) {
        return reply({
          'domains': [
            'https://dead.example.test',
            'https://other.example.test',
          ],
        });
      }
      expect(request.uri.path, isNot('/front/api/login'));
      return reply({'code': 5, 'msg': 'closed'});
    });
    addTearDown(fixture.dispose);
    fixture.api.origins
      ..origins = []
      ..current = null;

    await fixture.app.authenticate({'account': 'qa', 'password': 'test-only'});

    expect(fixture.app.authenticated, isFalse);
    expect(fixture.api.origins.current, isNull);
    expect(
      fixture.api.adapter.requests.any(
        (request) => request.uri.path.endsWith('/login'),
      ),
      isFalse,
    );
    expect(fixture.app.error, contains('无法获取服务线路'));
  });

  test('login moves off a dead line and signs in on the next one', () async {
    final dead = Uri.parse('https://dead.example.test');
    final good = Uri.parse('https://good.example.test');
    final fixture = AccountFixture((request) {
      if (request.uri.host == dead.host) {
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.connectionError,
        );
      }
      if (request.uri.path.endsWith('/app_config')) return ok({});
      if (request.uri.path.endsWith('/login')) {
        return ok(session(user: 'user-b').data);
      }
      return ok();
    });
    addTearDown(fixture.dispose);
    fixture.api.origins
      ..origins = [dead, good]
      ..current = dead;

    await fixture.app.authenticate({'account': 'qa', 'password': 'test-only'});

    expect(fixture.app.authenticated, isTrue);
    expect(fixture.api.vault.session?.userId, 'user-b');
    expect(fixture.api.origins.current, good);
    expect(
      fixture.api.adapter.requests
          .where((request) => request.uri.path.endsWith('/login'))
          .map((request) => request.uri.host),
      [dead.host, good.host],
    );
  });

  test('wrong password does not switch lines', () async {
    final dead = Uri.parse('https://dead.example.test');
    final good = Uri.parse('https://good.example.test');
    final fixture = AccountFixture((request) {
      expect(request.uri.host, dead.host);
      expect(request.uri.path, '/front/api/login');
      return reply({'code': 1101, 'msg': '账号或密码错误'});
    });
    addTearDown(fixture.dispose);
    fixture.api.origins
      ..origins = [dead, good]
      ..current = dead;

    await fixture.app.authenticate({'account': 'qa', 'password': 'test-only'});

    expect(fixture.app.authenticated, isFalse);
    expect(fixture.api.origins.current, dead);
    expect(fixture.api.adapter.requests, hasLength(1));
    expect(fixture.app.error, contains('账号或密码错误'));
  });

  test('register does not switch lines when the network fails', () async {
    final dead = Uri.parse('https://dead.example.test');
    final good = Uri.parse('https://good.example.test');
    final fixture = AccountFixture((request) {
      expect(request.uri.path, '/front/api/register/email');
      throw DioException(
        requestOptions: request,
        type: DioExceptionType.connectionError,
      );
    });
    addTearDown(fixture.dispose);
    fixture.api.origins
      ..origins = [dead, good]
      ..current = dead;

    await fixture.app.authenticate({
      'username': 'new-user',
      'password': 'test-only',
    }, register: true);

    expect(fixture.app.authenticated, isFalse);
    expect(fixture.api.origins.current, dead);
    expect(fixture.api.adapter.requests, hasLength(1));
    expect(fixture.app.error, contains('注册失败'));
  });
}
