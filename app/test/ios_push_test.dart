import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/ios-push');
  const imChannel = MethodChannel('flutter_openim_sdk');
  const token =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  late Json status;
  final nativeCalls = <MethodCall>[];
  final imCalls = <MethodCall>[];
  setUp(() {
    status = {
      'token': token,
      'bundle_id': 'top.haloim.app',
      'environment': 'production',
      'notification_permission': true,
    };
    nativeCalls.clear();
    imCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(imChannel, (call) async {
          imCalls.add(call);
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          nativeCalls.add(call);
          return call.method == 'status' ? status : null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(imChannel, null);
  });
  Future<(PushController, AppController, ApiFixture)> setup({
    Handler? handler,
  }) async {
    final fixture = ApiFixture(handler ?? (_) => ok({'bound': true}));
    await fixture.vault.save(session());
    final app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 1)..userId = 'user-a',
    )..authenticated = true;
    final push = PushController(
      app,
      channel: channel,
      android: false,
      ios: true,
    );
    addTearDown(push.stop);
    return (push, app, fixture);
  }

  test(
    'same legacy iOS identity binds ordinary APNs only once with existing API',
    () async {
      final (push, _, fixture) = await setup();
      await push.sync();
      await push.sync();
      expect(fixture.adapter.requests.length, 1);
      final request = fixture.adapter.requests.single;
      expect(request.uri.path, '/front/api/push/bind');
      expect(request.data['provider'], 'apns');
      expect(request.data['bundle_id'], 'top.haloim.app');
      expect(request.data['device_token'], token);
      expect(push.error, isEmpty);
    },
  );
  test(
    'sandbox tokens never overwrite the existing production APNs token',
    () async {
      status['environment'] = 'development';
      final (push, _, fixture) = await setup();
      await push.sync();
      expect(fixture.adapter.requests, isEmpty);
      expect(push.error, '当前版本暂不支持消息通知，请安装正式版本后重试');
    },
  );
  test('wrong bundle or denied permissions never bind', () async {
    final (push, _, fixture) = await setup();
    status['bundle_id'] = 'preview.wrong';
    await push.sync();
    expect(push.error, '当前应用暂不支持消息通知，请更新应用或联系客服');
    status['bundle_id'] = 'top.haloim.app';
    status['notification_permission'] = false;
    await push.sync();
    expect(fixture.adapter.requests, isEmpty);
    expect(push.error, contains('允许通知'));
  });
  test(
    'token rotation rebinds but logout does not invent an APNs unbind route',
    () async {
      final (push, app, fixture) = await setup();
      app.im.ready = true;
      await push.sync();
      status['token'] =
          'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';
      await push.sync();
      await push.unbind();
      expect(fixture.adapter.requests.length, 2);
      expect(nativeCalls.last.method, 'stop');
      expect(push.native, isEmpty);
      expect(imCalls.single.method, 'updateFcmToken');
      expect(
        imCalls.single.arguments['fcmToken'],
        'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
      );
      expect(imCalls.single.arguments['expireTime'], 1);
    },
  );
  test('late bind after logout cannot restore notification state', () async {
    final response = Completer<ResponseBody>(), arrived = Completer<void>();
    final (push, app, _) = await setup(
      handler: (_) {
        arrived.complete();
        return response.future;
      },
    );
    final binding = push.sync();
    await arrived.future;
    app.authenticated = false;
    await push.stop();
    response.complete(ok({'bound': true}));
    await binding;
    expect(push.native, isEmpty);
    expect(nativeCalls.where((c) => c.method == 'configure'), isEmpty);
  });
  test(
    'denied ordinary notifications do not prevent CallKit VoIP binding',
    () async {
      status['notification_permission'] = false;
      status['voip_token'] = token;
      status['foreground'] = false;
      final (push, _, fixture) = await setup();
      await push.sync();
      await push.updatePresence(false);
      final binds = fixture.adapter.requests
          .where((r) => r.path.endsWith('/bind'))
          .toList();
      expect(binds, hasLength(1));
      expect(binds.single.data['provider'], 'apns_voip');
      expect(push.error, '请在系统设置中允许新消息通知');
    },
  );
  test('VoIP reuses existing bind and sends no foreground lease during cold background launch', () async {
    status['voip_token'] = token;
    status['foreground'] = false;
    final (push, _, fixture) = await setup();
    await push.sync();
    await Future<void>.delayed(Duration.zero);
    await push.updatePresence(true);
    final binds = fixture.adapter.requests
        .where((r) => r.path.endsWith('/bind'))
        .toList();
    expect(binds.map((r) => r.data['provider']), ['apns', 'apns_voip']);
    final leases = fixture.adapter.requests.where(
      (r) => r.path.endsWith('/presence'),
    );
    expect(leases, isNotEmpty);
    expect(leases.every((r) => r.data['active'] == false), true);
    status['foreground'] = true;
    await push.updatePresence(true);
    expect(fixture.adapter.requests.last.data['active'], true);
    await push.unbind();
    expect(fixture.adapter.requests.last.uri.path, '/front/api/push/unbind');
    expect(fixture.adapter.requests.last.data, {
      'platform': 'ios',
      'provider': 'apns_voip',
      'device_token': token,
    });
  });

  test(
    'new login presence is not blocked or unlocked by an old account lease',
    () async {
      status['voip_token'] = token;
      status['foreground'] = true;
      final oldLease = Completer<ResponseBody>(),
          newLease = Completer<ResponseBody>();
      final oldArrived = Completer<void>(), newArrived = Completer<void>();
      var leases = 0;
      final (push, app, fixture) = await setup(
        handler: (request) {
          if (request.path.endsWith('/presence')) {
            if (++leases == 1) {
              oldArrived.complete();
              return oldLease.future;
            }
            if (leases == 2) {
              newArrived.complete();
              return newLease.future;
            }
          }
          return ok({'bound': true});
        },
      );
      await push.sync();
      await oldArrived.future;
      await push.stop();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'user-b'));
      app.im.userId = 'user-b';
      await push.start(requestPermission: false);
      await newArrived.future;
      oldLease.complete(ok());
      await Future<void>.delayed(Duration.zero);
      final update = push.updatePresence(false);
      await Future<void>.delayed(Duration.zero);
      expect(leases, 2);
      newLease.complete(ok());
      await update;
      expect(leases, 3);
      expect(fixture.adapter.requests.last.data['active'], false);
    },
  );

  test('VoIP unbind failure still clears explicit logout APNs slot', () async {
    status['voip_token'] = token;
    final (push, app, fixture) = await setup(
      handler: (request) {
        if (request.path.endsWith('/unbind')) {
          expect(nativeCalls.last.method, 'stop');
          return reply({'code': 401, 'msg': 'expired'}, status: 401);
        }
        return ok();
      },
    );
    app.im.ready = true;
    await push.sync();
    await expectLater(push.unbind(), throwsException);
    expect(imCalls.single.method, 'updateFcmToken');
    expect(imCalls.single.arguments['fcmToken'], token);
    expect(
      fixture.adapter.requests.where((r) => r.path.endsWith('/auth/refresh')),
      isEmpty,
    );
    expect(push.native, isEmpty);
  });

  test('account switch rebinds the saved device token for the new user', () async {
    final (push, app, fixture) = await setup();
    await push.sync();
    await push.stop();
    app.im.userId = 'user-b';
    await push.start(requestPermission: false);
    final binds = fixture.adapter.requests
        .where((r) => r.path.endsWith('/bind'))
        .toList();
    expect(binds, hasLength(2));
    expect(binds.last.data['device_token'], token);
    expect(binds.last.data['provider'], 'apns');
  });

  test(
    'expiry stop does not clear the shared APNs slot of another phone',
    () async {
      final (push, app, fixture) = await setup();
      app.im.ready = true;
      await push.sync();
      await push.stop();
      expect(imCalls, isEmpty);
      expect(fixture.adapter.requests.single.uri.path, '/front/api/push/bind');
    },
  );
}
