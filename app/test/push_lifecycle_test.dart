import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/push-lifecycle');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FutureOr<dynamic> Function(MethodCall call) native;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    native = (call) => call.method == 'status'
        ? {'state': 'connected', 'notification_permission': true}
        : null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return await native(call);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<(PushController, AppController, ApiFixture)> setup({
    Handler? handler,
    Duration nativeTimeout = const Duration(seconds: 6),
  }) async {
    final fixture = ApiFixture(
      handler ??
          (_) => ok({
            'ws_url': 'wss://notify.example.test/ws',
            'token': 'test-push-credential',
          }),
    );
    await fixture.vault.save(session());
    final app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 1)..userId = 'user-a',
    )..authenticated = true;
    final push = PushController(
      app,
      channel: channel,
      android: true,
      ios: false,
      nativeTimeout: nativeTimeout,
    );
    addTearDown(push.stop);
    return (push, app, fixture);
  }

  test(
    'an older status reply cannot overwrite a newer system setting',
    () async {
      final first = Completer<dynamic>();
      var count = 0;
      native = (call) {
        if (call.method != 'status') return null;
        return ++count == 1
            ? first.future
            : {'state': 'connected', 'notification_permission': true};
      };
      final (push, _, _) = await setup();
      final pending = push.readStatus();
      await push.readStatus();
      first.complete({
        'state': 'permission_denied',
        'notification_permission': false,
      });
      await pending;
      expect(push.native['notification_permission'], true);
    },
  );

  test(
    'logout and new login discard the previous account status reply',
    () async {
      final old = Completer<dynamic>();
      var count = 0;
      native = (call) {
        if (call.method != 'status') return null;
        return ++count == 1
            ? old.future
            : {
                'state': 'connected',
                'pending': 'new-owner',
                'notification_permission': true,
              };
      };
      final (push, app, fixture) = await setup();
      final pending = push.readStatus();
      await push.stop();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'user-b'));
      app.im.userId = 'user-b';
      await push.start(requestPermission: false);
      old.complete({'state': 'connected', 'pending': 'old-owner'});
      await pending;
      expect(push.pendingRaw, 'new-owner');
    },
  );

  test(
    'new account binding is not blocked behind an old network request',
    () async {
      final old = Completer<ResponseBody>();
      final arrived = Completer<void>();
      var requests = 0;
      final (push, app, fixture) = await setup(
        handler: (_) {
          if (++requests == 1) {
            arrived.complete();
            return old.future;
          }
          return ok({
            'ws_url': 'wss://notify.example.test/ws',
            'token': 'new-token',
          });
        },
      );
      final previous = push.sync();
      await arrived.future;
      await push.stop();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'user-b'));
      app.im.userId = 'user-b';
      await push.start(requestPermission: false);
      expect(calls.where((call) => call.method == 'configure'), hasLength(1));
      expect(
        calls
            .lastWhere((call) => call.method == 'configure')
            .arguments['user_id'],
        'user-b',
      );
      old.complete(
        ok({'ws_url': 'wss://notify.example.test/ws', 'token': 'old-token'}),
      );
      await previous;
      expect(calls.where((call) => call.method == 'configure'), hasLength(1));
    },
  );

  test(
    'a late native configure reply cannot stop the new login service',
    () async {
      final oldReply = Completer<void>();
      final arrived = Completer<void>();
      var configured = 0;
      native = (call) {
        if (call.method == 'status') {
          return {'state': 'connected', 'notification_permission': true};
        }
        if (call.method == 'configure' && ++configured == 1) {
          arrived.complete();
          return oldReply.future;
        }
        return null;
      };
      final (push, app, fixture) = await setup();
      final previous = push.sync();
      await arrived.future;
      await push.stop();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'user-b'));
      app.im.userId = 'user-b';
      await push.start(requestPermission: false);
      expect(configured, 2);
      oldReply.complete();
      await previous;
      expect(calls.where((call) => call.method == 'stop'), hasLength(1));
      expect(push.native['state'], 'connected');
    },
  );

  test(
    'session expiry invalidates status even before native stop completes',
    () async {
      final old = Completer<dynamic>();
      native = (call) => call.method == 'status' ? old.future : null;
      final (push, _, fixture) = await setup();
      final pending = push.readStatus();
      await fixture.vault.clear();
      old.complete({'state': 'connected', 'pending': 'expired-session'});
      await pending;
      expect(push.native, isEmpty);
    },
  );

  test(
    'native status timeout releases binding so an explicit retry can recover',
    () async {
      final lost = Completer<dynamic>();
      native = (call) => call.method == 'status' ? lost.future : null;
      final (push, _, fixture) = await setup(
        nativeTimeout: const Duration(milliseconds: 10),
      );
      await push.sync();
      expect(push.error, contains('超时'));
      expect(fixture.adapter.requests, isEmpty);
      native = (call) => call.method == 'status'
          ? {'state': 'connected', 'notification_permission': true}
          : null;
      await push.start(requestPermission: false, force: true);
      expect(push.error, isEmpty);
      expect(calls.where((call) => call.method == 'configure'), hasLength(1));
      lost.complete({'state': 'invalid', 'notification_permission': false});
      await Future<void>.delayed(Duration.zero);
      expect(push.native['notification_permission'], true);
    },
  );

  test(
    'malformed or failing native status is not treated as denied or enabled',
    () async {
      final (push, _, fixture) = await setup();
      for (final response in <dynamic>[
        null,
        [],
        {1: 'invalid'},
        {'notification_permission': 'true'},
      ]) {
        native = (call) => call.method == 'status' ? response : null;
        await push.sync();
        expect(push.error, '暂时无法获取通知状态，请稍后重试');
        expect(push.native, isEmpty);
      }
      native = (_) => throw PlatformException(
        code: 'unavailable',
        message: 'system service failure',
      );
      await push.sync();
      expect(push.error, isNotEmpty);
      expect(fixture.adapter.requests, isEmpty);
      native = (_) => null;
    },
  );

  test(
    'repeated starts coalesce and a forced repair performs one extra bind',
    () async {
      final first = Completer<ResponseBody>();
      final arrived = Completer<void>();
      var requests = 0;
      final (push, _, _) = await setup(
        handler: (_) {
          if (++requests == 1) {
            arrived.complete();
            return first.future;
          }
          return ok({
            'ws_url': 'wss://notify.example.test/ws',
            'token': 'push-token',
          });
        },
      );
      final starting = push.start(requestPermission: false);
      await arrived.future;
      await push.start(requestPermission: false);
      await push.start(requestPermission: false);
      first.complete(
        ok({'ws_url': 'wss://notify.example.test/ws', 'token': 'push-token'}),
      );
      await starting;
      await push.start(requestPermission: false);
      expect(requests, 1);
      await push.start(requestPermission: false, force: true);
      expect(requests, 2);
    },
  );

  test(
    'denied permission remains denied and channel switches are retained',
    () async {
      native = (call) => call.method == 'status'
          ? {
              'state': 'connected',
              'notification_permission': false,
              'message_channel_enabled': false,
              'call_channel_enabled': true,
            }
          : null;
      final (push, _, fixture) = await setup();
      await push.start(requestPermission: false);
      expect(
        fixture.adapter.requests.single.data['notification_permission'],
        false,
      );
      expect(push.native['notification_permission'], false);
      expect(push.native['message_channel_enabled'], false);
      expect(push.native['call_channel_enabled'], true);
    },
  );

  test(
    'native stop timeout cannot leave the Dart retry timer running',
    () async {
      final stop = Completer<void>();
      final (push, _, fixture) = await setup(
        nativeTimeout: const Duration(milliseconds: 10),
      );
      await push.start(requestPermission: false);
      native = (call) => call.method == 'stop' ? stop.future : null;
      await expectLater(push.stop(), throwsA(isA<ApiError>()));
      expect(push.native, isEmpty);
      push.foreground(true);
      await push.sync(force: true);
      expect(fixture.adapter.requests, hasLength(1));
      stop.complete();
    },
  );

  test('local push stops before an offline remote unbind completes', () async {
    final remote = Completer<ResponseBody>();
    final arrived = Completer<void>();
    final (push, _, _) = await setup(
      handler: (request) {
        if (request.path.endsWith('/unbind')) {
          expect(calls.last.method, 'stop');
          arrived.complete();
          return remote.future;
        }
        return ok({'ws_url': 'wss://notify.example.test/ws', 'token': 'token'});
      },
    );
    await push.start(requestPermission: false);
    final exit = push.unbind();
    await arrived.future;
    expect(push.native, isEmpty);
    push.foreground(true);
    await push.sync(force: true);
    expect(calls.where((c) => c.method == 'configure'), hasLength(1));
    remote.complete(ok());
    await exit;
  });

  test('expired unbind never refreshes credentials or restarts push', () async {
    final (push, _, fixture) = await setup(
      handler: (_) => reply({'code': 401, 'msg': 'expired'}, status: 401),
    );
    await expectLater(push.unbind(), throwsA(isA<ApiError>()));
    expect(calls.single.method, 'stop');
    expect(fixture.adapter.requests.single.uri.path, '/front/api/push/unbind');
    expect(push.native, isEmpty);
  });
}
