import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/contacts_page.dart';
import 'package:linkx_flutter/ui/social_pages.dart';

import 'support/fakes.dart';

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

  ({ApiFixture fixture, AppController app}) create(Handler handler) {
    final fixture = ApiFixture(handler)..vault.session = session();
    final im = OpenImService(fixture.origins, 2)..ready = true;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
      if (call.method == 'getFriendList') {
        return jsonEncode([
          {'userID': 'fixture-a', 'nickname': '很长的联系人昵称用于验证大字体排版'},
          {'userID': 'fixture-b', 'nickname': '陈一诺'},
        ]);
      }
      return jsonEncode([]);
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
    return (
      fixture: fixture,
      app: AppController(api: fixture.api, vault: fixture.vault, im: im),
    );
  }

  Future<void> mount(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('social-hardening-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final join in [false, true]) {
    testWidgets('${join ? 'join' : 'create'} rejects blank input visibly', (
      tester,
    ) async {
      final state = create((_) => ok());
      await mount(
        tester,
        join ? JoinGroupPage(app: state.app) : CreateGroupPage(app: state.app),
        size: const Size(320, 568),
        scale: 1.8,
      );
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.text(join ? '请输入群邀请码' : '请输入群名称'), findsOneWidget);
      expect(state.fixture.adapter.requests, isEmpty);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('social-hardening-preview')),
        matchesGoldenFile(
          'goldens/${join ? 'join' : 'create'}-validation-large-text.png',
        ),
      );
    });

    testWidgets('${join ? 'join' : 'create'} serializes submits and recovers', (
      tester,
    ) async {
      final response = Completer<ResponseBody>();
      final state = create((_) => response.future);
      await mount(
        tester,
        join ? JoinGroupPage(app: state.app) : CreateGroupPage(app: state.app),
      );
      await tester.enterText(
        find.byType(TextFormField),
        join ? 'abc123' : '测试讨论组',
      );
      final action = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      action();
      action();
      for (var i = 0; i < 20 && state.fixture.adapter.requests.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(state.fixture.adapter.requests, hasLength(1));
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      response.complete(reply({'code': 400, 'msg': '暂时无法处理，请重试'}));
      for (
        var i = 0;
        i < 20 && find.textContaining('暂时无法处理，请重试').evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('暂时无法处理，请重试'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        join ? 'abc123' : '测试讨论组',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('contact selection fits landscape keyboard and large text', (
    tester,
  ) async {
    final state = create((_) => ok());
    await mount(
      tester,
      ChooseContactsPage(app: state.app),
      size: const Size(640, 360),
      scale: 1.8,
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byType(FilledButton),
      80,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('contact selection explains no matches and clears its filter', (
    tester,
  ) async {
    final state = create((_) => ok());
    await mount(tester, ChooseContactsPage(app: state.app));
    await tester.enterText(find.byType(TextField), '找不到的昵称');
    await tester.pumpAndSettle();
    expect(find.textContaining('没有找到联系人'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('陈一诺'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'empty user search gives field feedback without sending a request',
    (tester) async {
      final state = create((_) => ok());
      await mount(
        tester,
        SearchUserPage(app: state.app),
        size: const Size(320, 568),
        scale: 1.8,
      );
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 LINKX 号或昵称'), findsOneWidget);
      expect(state.fixture.adapter.requests, isEmpty);
      await tester.enterText(find.byType(TextField), '林小溪');
      await tester.pumpAndSettle();
      expect(find.text('请输入 LINKX 号或昵称'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'friend request confirmation is single-flight and cancellation restores button',
    (tester) async {
      final state = create(
        (_) => ok({
          'data': [
            {'user_id': 'fixture-contact', 'nickname': '林小溪'},
          ],
        }),
      );
      await mount(tester, SearchUserPage(app: state.app));
      await tester.enterText(find.byType(TextField), '林小溪');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      final add = tester
          .widget<TextButton>(find.widgetWithText(TextButton, '添加'))
          .onPressed!;
      add();
      add();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, '添加', skipOffstage: false),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '添加'))
            .onPressed,
        isNotNull,
      );
      expect(
        state.fixture.adapter.requests,
        hasLength(1),
        reason: 'Cancellation sends no friend mutation',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
