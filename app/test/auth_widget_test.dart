import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/saved_login.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/main.dart';
import 'package:linkx_flutter/ui/home_page.dart';

import 'support/fakes.dart';
import 'support/webview_fake.dart';

void main() {
  Future<ApiFixture> mount(
    WidgetTester tester,
    Size size, {
    Handler? handler,
    void Function(ApiFixture fixture)? prepare,
    void Function(AppController app)? configure,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture(handler ?? (_) => ok());
    prepare?.call(fixture);
    final app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 2),
    )..initializing = false;
    configure?.call(app);
    installRecordingWebView();
    await tester.pumpWidget(LinkxApp(app: app));
    await tester.pumpAndSettle();
    return fixture;
  }

  testWidgets('launch screen leaves after a restored session finishes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    final im = OpenImService(fixture.origins, 2);
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    addTearDown(app.calls.dispose);
    installRecordingWebView();
    await tester.pumpWidget(LinkxApp(app: app));
    expect(find.text('正在连接…'), findsOneWidget);

    // Account key changes while startup is still showing the launch route.
    // No saved session, so the inbox does not open a realtime socket.
    app.authenticated = true;
    app.notifyListeners();
    await tester.pump();
    expect(find.text('正在连接…'), findsOneWidget);

    app.initializing = false;
    app.notifyListeners();
    await tester.pump();
    expect(find.text('正在连接…'), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('launch screen leaves for login when startup finds no session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    final im = OpenImService(fixture.origins, 2);
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(LinkxApp(app: app));
    expect(find.text('正在连接…'), findsOneWidget);

    app.initializing = false;
    app.notifyListeners();
    await tester.pump();
    expect(find.text('正在连接…'), findsNothing);
    expect(find.text('登录'), findsWidgets);
    expect(find.text('使用账号和密码登录。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'small-screen login validates locally and makes no request on empty submit',
    (tester) async {
      final fixture = await mount(tester, const Size(320, 568));
      await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
      await tester.tap(find.widgetWithText(FilledButton, '登录'));
      await tester.pumpAndSettle();
      expect(find.text('请输入账号'), findsOneWidget);
      expect(find.text('请输入密码'), findsOneWidget);
      expect(fixture.adapter.requests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'registration can scroll in landscape with keyboard without overflow',
    (tester) async {
      await mount(tester, const Size(800, 360));
      await tester.ensureVisible(find.text('注册账号'));
      await tester.tap(find.text('注册账号'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(FilledButton, '注册'));
      await tester.tap(find.widgetWithText(FilledButton, '注册'));
      await tester.pumpAndSettle();
      expect(find.text('请输入6位邀请码'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('server flags keep the existing strict 1 semantics', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 2),
    );
    for (final value in [0, '0', 'false', false, 'unexpected', '']) {
      app.appConfig['flag'] = value;
      expect(app.enabled('flag'), isFalse);
    }
    app.appConfig['flag'] = '1';
    expect(app.enabled('flag'), isTrue);
    expect(app.enabled('missing', fallback: false), isFalse);
  });
  testWidgets('login fields support autofill and next/done keyboard actions', (
    tester,
  ) async {
    await mount(tester, const Size(390, 844));
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields.first.autofillHints, contains(AutofillHints.username));
    expect(fields.first.textInputAction, TextInputAction.next);
    expect(fields.first.autocorrect, isFalse);
    expect(fields.first.enableSuggestions, isFalse);
    expect(fields.last.autofillHints, contains(AutofillHints.password));
    expect(fields.last.textInputAction, TextInputAction.done);
    expect(fields.last.autocorrect, isFalse);
    expect(fields.last.enableSuggestions, isFalse);
    await tester.tap(find.byType(TextFormField).first);
    await tester.enterText(find.byType(TextFormField).first, 'preview-user');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(
      tester.testTextInput.setClientArgs?['inputAction'],
      'TextInputAction.done',
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('password visibility toggles without losing entered text', (
    tester,
  ) async {
    await mount(tester, const Size(390, 844));
    await tester.enterText(find.byType(TextFormField).last, 'example-password');
    await tester.tap(find.byTooltip('显示或隐藏密码'));
    await tester.pumpAndSettle();
    final password = tester.widgetList<TextField>(find.byType(TextField)).last;
    expect(password.obscureText, isFalse);
    expect(password.controller?.text, 'example-password');
    expect(tester.takeException(), isNull);
  });
  testWidgets('large accessibility text fits the smallest phone layout', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, const Size(320, 568));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('注册账号'));
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending verification code keeps its email and form stable', (
    tester,
  ) async {
    final pending = Completer<ResponseBody>();
    final fixture = await mount(
      tester,
      const Size(390, 844),
      handler: (_) => pending.future,
    );
    await tester.ensureVisible(find.text('忘记密码'));
    await tester.tap(find.text('忘记密码'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '邮箱'),
      'fixture@example.test',
    );
    await tester.ensureVisible(find.text('获取验证码'));
    final send = tester
        .widget<TextButton>(find.widgetWithText(TextButton, '获取验证码'))
        .onPressed!;
    send();
    send();
    for (var i = 0; i < 20 && fixture.adapter.requests.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(fixture.adapter.requests, hasLength(1));
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.enabled, isFalse);
    }
    final back = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '返回登录',
    );
    expect(tester.widget<IconButton>(back).onPressed, isNull);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    pending.complete(reply({'code': 400, 'msg': '验证码发送失败，请重试'}));
    for (
      var i = 0;
      i < 20 && find.textContaining('验证码发送失败，请重试').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('验证码发送失败，请重试'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '获取验证码'))
          .onPressed,
      isNotNull,
    );
    expect(tester.widget<IconButton>(back).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'verification completion after leaving cannot update disposed page',
    (tester) async {
      final pending = Completer<ResponseBody>();
      await mount(tester, const Size(390, 844), handler: (_) => pending.future);
      await tester.ensureVisible(find.text('忘记密码'));
      await tester.tap(find.text('忘记密码'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, '邮箱'),
        'fixture@example.test',
      );
      await tester.ensureVisible(find.text('获取验证码'));
      await tester.tap(find.text('获取验证码'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      pending.complete(ok());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved login is filled and a failed attempt names the account',
    (tester) async {
      final pending = Completer<ResponseBody>();
      final fixture = await mount(
        tester,
        const Size(390, 844),
        handler: (request) => request.uri.path.endsWith('/login')
            ? pending.future
            : ok(),
        prepare: (fixture) {
          fixture.store.values[SavedLogin.accountKey] = '欧耶';
          fixture.store.values[SavedLogin.passwordKey] = 's3cret-value';
        },
      );
      expect(find.text('记住账号密码'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      expect(find.text('欧耶'), findsOneWidget);
      final password = tester.widget<TextField>(find.byType(TextField).last);
      expect(password.obscureText, isTrue);
      expect(password.controller?.text, 's3cret-value');
      await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
      await tester.tap(find.widgetWithText(FilledButton, '登录'));
      await tester.pump();
      expect(find.text('正在登录「欧耶」…'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('正在登录「欧耶」…')).data,
        isNot(contains('s3cret-value')),
      );
      pending.complete(reply({'code': 1101, 'msg': '密码错误'}));
      for (
        var i = 0;
        i < 30 && find.text('「欧耶」登录失败：密码错误').evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(find.text('「欧耶」登录失败：密码错误'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('「欧耶」登录失败：密码错误')).data,
        isNot(contains('s3cret-value')),
      );
      expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
      expect(find.text('正在登录「欧耶」…'), findsNothing);
      expect(
        fixture.store.values[SavedLogin.passwordKey],
        's3cret-value',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a saved session that is not restored shows a blank login form',
    (tester) async {
      await mount(
        tester,
        const Size(390, 844),
        prepare: (fixture) {
          fixture.vault.session = session().merge({'username': '欧耶'});
        },
      );
      expect(find.text('使用账号和密码登录。'), findsOneWidget);
      expect(find.text('重新连接并恢复登录'), findsNothing);
      expect(find.text('网络连接失败，请检查网络后重试'), findsNothing);
      expect(find.text('欧耶'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
        isEmpty,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller?.text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
