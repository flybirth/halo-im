import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/main.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/auth_page.dart';
import 'package:linkx_flutter/ui/favorites_page.dart';
import 'package:linkx_flutter/ui/home_page.dart';
import 'package:linkx_flutter/ui/shared.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> copied;
  Future<void> Function()? beforeCopy;
  setUp(() {
    copied = [];
    beforeCopy = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            await beforeCopy?.call();
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Future<void> mount(WidgetTester tester, {String text = 'copy value'}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  copyWithFeedback(context, text, successMessage: '内容已复制'),
              child: const Text('复制内容'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('copy feedback waits for actual platform success', (
    tester,
  ) async {
    final pending = Completer<void>();
    beforeCopy = () => pending.future;
    await mount(tester);
    await tester.tap(find.text('复制内容'));
    await tester.pump();
    expect(find.text('内容已复制'), findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
    expect(copied, ['copy value']);
    expect(find.text('内容已复制'), findsOneWidget);
    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.margin!.resolve(TextDirection.ltr).bottom, 144);
  });

  testWidgets('clipboard failure is Chinese and never claims success', (
    tester,
  ) async {
    beforeCopy = () async => throw PlatformException(
      code: 'clipboard_error',
      message: 'Clipboard unavailable',
    );
    await mount(tester);
    await tester.tap(find.text('复制内容'));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);
    expect(find.text('复制失败，请重试'), findsOneWidget);
    expect(find.text('内容已复制'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('copy notice fits a short landscape viewport with keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 140);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await mount(tester);
    await tester.tap(find.text('复制内容'));
    await tester.pumpAndSettle();
    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.margin!.resolve(TextDirection.ltr).bottom, 16);
    expect(tester.getRect(find.byType(SnackBar)).top, greaterThanOrEqualTo(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty content does not overwrite clipboard', (tester) async {
    await mount(tester, text: '  ');
    await tester.tap(find.text('复制内容'));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);
    expect(find.text('暂无可复制的内容'), findsOneWidget);
  });

  testWidgets('repeated copies do not queue stale confirmations', (
    tester,
  ) async {
    await mount(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('复制内容'));
      await tester.pumpAndSettle();
      expect(find.text('内容已复制'), findsOneWidget);
    }
    expect(copied.length, 3);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('leaving during copy does not show stale toast or throw', (
    tester,
  ) async {
    final pending = Completer<void>();
    beforeCopy = () => pending.future;
    await mount(tester);
    await tester.tap(find.text('复制内容'));
    await tester.pumpWidget(const SizedBox());
    pending.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'actual invite code and link buttons report the copied content type',
    (tester) async {
      const code = 'LINKX123';
      const link = 'https://im.example.test/register?invitation_code=LINKX123';
      final fixture = ApiFixture(
        (_) => ok({'invite_code': code, 'invite_link': link}),
      );
      fixture.vault.session = session();
      final im = OpenImService(fixture.origins, 2);
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: InvitePage(app: app),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制邀请码'));
      await tester.pumpAndSettle();
      expect(copied.last, code);
      expect(find.text('邀请码已复制'), findsOneWidget);
      await tester.tap(find.text('复制邀请链接'));
      await tester.pumpAndSettle();
      expect(copied.last, link);
      expect(find.text('邀请链接已复制'), findsOneWidget);
      expect(find.text('邀请码已复制'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      im.dispose();
    },
  );

  testWidgets(
    'copy feedback stays visible after the real home account invite navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const code = 'LINKX123';
      const link = 'https://im.example.test/register?invitation_code=LINKX123';
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/invite_info')) {
          return ok({'invite_code': code, 'invite_link': link});
        }
        if (request.path.endsWith('/profile')) {
          return ok({'nickname': 'Test'});
        }
        return ok({'status': 'idle'});
      });
      fixture.vault.session = session();
      final im = OpenImService(fixture.origins, 2)
        ..ready = true
        ..connection = '已连接';
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
        ..initializing = false
        ..authenticated = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: InvitePage(app: app),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(InvitePage), findsOneWidget);
      for (final entry in {
        '复制邀请码': (code, '邀请码已复制'),
        '复制邀请链接': (link, '邀请链接已复制'),
      }.entries) {
        await tester.tap(find.text(entry.key));
        await tester.pumpAndSettle();
        expect(copied.last, entry.value.$1);
        expect(find.text(entry.value.$2), findsOneWidget);
        final bar = tester.getRect(find.byType(SnackBar));
        final viewport =
            tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(bar.top, greaterThanOrEqualTo(0));
        expect(bar.bottom, lessThanOrEqualTo(viewport.height));
        expect(bar.left, greaterThanOrEqualTo(0));
        expect(bar.right, lessThanOrEqualTo(viewport.width));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      app.calls.dispose();
      im.dispose();
    },
  );

  testWidgets(
    'Flutter menus and dialog labels stay Chinese on an English device',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final fixture = ApiFixture((_) => ok());
      final im = OpenImService(fixture.origins, 2);
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
        ..initializing = false;
      await tester.pumpWidget(LinkxApp(app: app));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(AuthPage));
      expect(Localizations.localeOf(context), const Locale('zh', 'CN'));
      final labels = MaterialLocalizations.of(context);
      expect(labels.copyButtonLabel, '复制');
      expect(labels.pasteButtonLabel, '粘贴');
      expect(labels.selectAllButtonLabel, '全选');
      expect(labels.cancelButtonLabel, '取消');
      expect(labels.okButtonLabel, '确定');
      await tester.pumpWidget(const SizedBox());
      im.dispose();
    },
  );
}
