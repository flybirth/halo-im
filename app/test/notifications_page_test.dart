import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/notifications_page.dart';

import 'support/fakes.dart';

class _NotificationApp extends AppController {
  _NotificationApp(ApiFixture fixture)
    : super(
        api: fixture.api,
        vault: fixture.vault,
        im: OpenImService(fixture.origins, 2),
      );
  late final _testPush = PushController(this, android: true, ios: false);
  @override
  PushController get push => _testPush;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    for (final font in {
      'Geist Sans': 'Geist.ttf',
      'Noto Sans SC': 'NotoSansSC.ttf',
      'Chakra Petch': 'ChakraPetch-Medium.ttf',
    }.entries) {
      await (FontLoader(
        font.key,
      )..addFont(rootBundle.load('assets/fonts/${font.value}'))).load();
    }
  });
  const channel = MethodChannel('linkx/push');
  late Json status;
  late List<String> calls;
  bool failStatus = false;
  Completer<void>? waitStatus;
  bool failSettings = false;
  Completer<void>? waitSettings;
  setUp(() {
    status = {'notification_permission': false, 'state': 'connected'};
    calls = [];
    failStatus = false;
    waitStatus = null;
    failSettings = false;
    waitSettings = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'status') {
            await waitStatus?.future;
            if (failStatus) throw PlatformException(code: 'unavailable');
            return status;
          }
          if (call.method == 'settings') {
            await waitSettings?.future;
            if (failSettings) throw PlatformException(code: 'settings_failed');
          }
          if (call.method == 'configure') status['state'] = 'connected';
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<_NotificationApp> mount(
    WidgetTester tester, {
    double scale = 1,
    Size size = const Size(390, 844),
    String error = '',
    bool authenticated = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture(
      (_) => ok({
        'ws_url': 'wss://notify.example.test/ws',
        'token': 'fixture-token',
      }),
    );
    if (authenticated) fixture.vault.session = session();
    final app = _NotificationApp(fixture)..authenticated = authenticated;
    if (authenticated) app.im.userId = 'user-a';
    app.push.error = error;
    addTearDown(app.im.dispose);
    addTearDown(app.push.stop);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('notifications-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: NotificationsPage(app: app),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return app;
  }

  testWidgets(
    'disabled permission explains the action without internal details',
    (tester) async {
      await mount(tester);
      expect(find.text('开启新消息提醒'), findsOneWidget);
      expect(find.text('去开启'), findsOneWidget);
      expect(find.text('后台消息连接'), findsNothing);
      expect(calls, ['status']);
      await tester.tap(find.text('去开启'));
      await tester.pumpAndSettle();
      expect(calls, ['status', 'settings']);
      await expectLater(
        find.byKey(const ValueKey('notifications-preview')),
        matchesGoldenFile('goldens/notifications-disabled-phone.png'),
      );
    },
  );

  testWidgets('returning from system settings refreshes actual permission', (
    tester,
  ) async {
    await mount(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    status['notification_permission'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('系统通知已开启'), findsOneWidget);
    expect(find.text('去开启'), findsNothing);
    expect(find.text('通知设置'), findsOneWidget);
    expect(calls.where((call) => call == 'status'), hasLength(2));
    expect(
      calls.where((call) => call == 'register' || call == 'configure'),
      isEmpty,
    );
    await expectLater(
      find.byKey(const ValueKey('notifications-preview')),
      matchesGoldenFile('goldens/notifications-enabled-phone.png'),
    );
  });

  testWidgets('service errors are actionable but hide developer diagnostics', (
    tester,
  ) async {
    status['notification_permission'] = true;
    status['state'] = 'registration_failed';
    await mount(tester, error: 'APNs token / TestFlight / SDK internal');
    expect(find.text('消息提醒暂不可用'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.textContaining('APNs'), findsNothing);
    expect(find.textContaining('token'), findsNothing);
    expect(find.textContaining('TestFlight'), findsNothing);
    expect(find.textContaining('自建'), findsNothing);
    expect(find.textContaining('真机'), findsNothing);
  });

  testWidgets('read failure never pretends permission was denied', (
    tester,
  ) async {
    failStatus = true;
    await mount(tester);
    expect(find.text('暂时无法获取通知状态'), findsOneWidget);
    expect(find.text('开启新消息提醒'), findsNothing);
    failStatus = false;
    status['notification_permission'] = true;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('系统通知已开启'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('permission is not assumed before the native response', (
    tester,
  ) async {
    waitStatus = Completer<void>();
    await mount(tester);
    expect(find.text('正在查看通知设置'), findsOneWidget);
    expect(find.text('去开启'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    waitStatus!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text in a small screen stays readable and scrollable', (
    tester,
  ) async {
    status['notification_permission'] = true;
    status['state'] = 'background_restricted';
    await mount(tester, size: const Size(320, 640), scale: 1.8);
    await tester.ensureVisible(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('后台提醒受限'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('notifications-preview')),
      matchesGoldenFile('goldens/notifications-large-text.png'),
    );
  });

  testWidgets('opening settings never pretends notification is enabled', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('去开启'));
    await tester.pumpAndSettle();
    expect(find.text('开启新消息提醒'), findsOneWidget);
    expect(find.text('系统通知已开启'), findsNothing);
    expect(find.textContaining('离开应用时也能收到'), findsNothing);
    expect(
      calls.where((value) => value == 'configure' || value == 'register'),
      isEmpty,
    );
  });

  testWidgets('disabled message channel is not confused with app permission', (
    tester,
  ) async {
    status['notification_permission'] = true;
    status['message_channel_enabled'] = false;
    await mount(tester);
    expect(find.text('新消息提醒已关闭'), findsOneWidget);
    expect(find.text('系统通知已开启'), findsNothing);
    expect(find.text('去开启'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await expectLater(
      find.byKey(const ValueKey('notifications-preview')),
      matchesGoldenFile('goldens/notifications-message-channel-disabled.png'),
    );
    status['message_channel_enabled'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('系统通知已开启'), findsOneWidget);
  });

  testWidgets('repeated setting taps launch only one native request', (
    tester,
  ) async {
    waitSettings = Completer<void>();
    await mount(tester);
    await tester.tap(find.text('去开启'));
    await tester.tap(find.text('去开启'));
    await tester.pump();
    expect(calls.where((value) => value == 'settings'), hasLength(1));
    expect(find.text('正在打开…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    waitSettings!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('native settings failure remains actionable and does not crash', (
    tester,
  ) async {
    failSettings = true;
    await mount(tester);
    await tester.tap(find.text('去开启'));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法打开通知设置，请在手机设置中找到 Halo'), findsOneWidget);
    expect(find.text('系统通知已开启'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings timeout and late response cannot grant permission', (
    tester,
  ) async {
    waitSettings = Completer<void>();
    await mount(tester);
    await tester.tap(find.text('去开启'));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法打开通知设置，请在手机设置中找到 Halo'), findsOneWidget);
    waitSettings!.complete();
    await tester.pumpAndSettle();
    expect(find.text('系统通知已开启'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown status retry ignores repeated taps', (tester) async {
    failStatus = true;
    await mount(tester);
    failStatus = false;
    waitStatus = Completer<void>();
    await tester.tap(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(calls.where((value) => value == 'status'), hasLength(2));
    waitStatus!.complete();
    await tester.pumpAndSettle();
    expect(find.text('开启新消息提醒'), findsOneWidget);
    expect(calls.where((value) => value == 'configure'), isEmpty);
  });

  testWidgets('service retry configures once without requesting permission', (
    tester,
  ) async {
    status['notification_permission'] = true;
    status['state'] = 'disconnected';
    final app = await mount(tester, authenticated: true);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(calls.where((value) => value == 'configure'), hasLength(1));
    expect(find.text('消息提醒暂不可用'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await app.push.stop();
  });
}
