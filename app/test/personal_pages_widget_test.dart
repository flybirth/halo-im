import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/app_version.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/account_page.dart';
import 'package:linkx_flutter/ui/contacts_page.dart';
import 'package:linkx_flutter/ui/discover_page.dart';

import 'support/fakes.dart';

// Synthetic local fixtures only: no live account, server writes or real chats.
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

  Future<ApiFixture> mount(
    WidgetTester tester,
    String page, {
    Size size = const Size(390, 844),
    double scale = 1,
    bool empty = false,
    bool fail = false,
    bool fallback = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((options) {
      if (fail) return reply({'code': 500, 'message': '网络暂时不可用'});
      if (options.path.endsWith('/user/profile')) {
        return ok({'nickname': '林小溪', 'registration_no': '1234567890'});
      }
      if (options.path.endsWith('/discover/apps')) {
        return ok(
          empty
              ? []
              : [
                  {
                    'name': '协作空间',
                    'description': '查看团队服务与常用入口',
                    'target_url': 'https://example.test/work',
                  },
                  {
                    'name': '帮助中心',
                    'description': '了解常见问题与使用方法',
                    'target_url': 'https://example.test/help',
                  },
                ],
        );
      }
      if (options.path.endsWith('/discover/news')) {
        return ok(
          empty
              ? []
              : [
                  {
                    'title': '让沟通更简单，让协作更轻松',
                    'source': '产品动态',
                    'summary': '一起发现更清晰、更专注的沟通体验。',
                    'target_url': 'https://example.test/news',
                  },
                  {
                    'title': '保护账号安全，从这些小习惯开始',
                    'source': '安全指南',
                    'target_url': 'https://example.test/security',
                  },
                ],
        );
      }
      return ok([]);
    });
    fixture.vault.session = session();
    final im = OpenImService(fixture.origins, 2)..ready = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (fail) {
            throw PlatformException(code: 'offline', message: '网络暂时不可用');
          }
          if (call.method == 'getFriendList') {
            return jsonEncode(
              empty
                  ? []
                  : [
                      {
                        'userID': 'fixture-a',
                        'nickname': '林小溪',
                        'remark': '小溪',
                      },
                      {'userID': 'fixture-b', 'nickname': '陈一诺'},
                      {'userID': 'fixture-c', 'nickname': '方予安'},
                      {'userID': 'fixture-d', 'nickname': '一个比较长的联系人昵称用于验证排版'},
                    ],
            );
          }
          if (call.method == 'getJoinedGroupList') {
            return jsonEncode(
              empty
                  ? []
                  : [
                      {
                        'groupID': 'fixture-group',
                        'groupName': '产品讨论组',
                        'memberCount': 8,
                      },
                    ],
            );
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
      ..appConfig['discover_fallback_enabled'] = fallback ? 1 : 0;
    final title = {'contacts': '通讯录', 'account': '我的', 'discover': '发现'}[page]!;
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('personal-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            appBar: AppBar(title: Text(title)),
            body: switch (page) {
              'contacts' => ContactsPage(app: app),
              'account' => AccountPage(app: app),
              _ => DiscoverPage(app: app),
            },
            bottomNavigationBar: NavigationBar(
              selectedIndex: {
                'contacts': 1,
                'discover': 2,
                'account': 3,
              }[page]!,
              onDestinationSelected: (_) {},
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.chat_bubble_outline_rounded),
                  label: '消息',
                ),
                NavigationDestination(
                  icon: Icon(Icons.people_outline_rounded),
                  label: '通讯录',
                ),
                NavigationDestination(
                  icon: Icon(Icons.explore_outlined),
                  label: '发现',
                ),
                NavigationDestination(
                  icon: Icon(Icons.person_outline_rounded),
                  label: '我的',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fixture;
  }

  for (final page in ['contacts', 'account', 'discover']) {
    for (final compact in [false, true]) {
      testWidgets('$page ${compact ? 'small large-text' : 'phone'} preview', (
        tester,
      ) async {
        await mount(
          tester,
          page,
          size: compact ? const Size(320, 640) : const Size(390, 844),
          scale: compact ? 1.8 : 1,
        );
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const ValueKey('personal-preview')),
          matchesGoldenFile(
            'goldens/$page-${compact ? 'small-large-text' : 'phone'}.png',
          ),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      });
    }
  }

  testWidgets(
    'contacts search, group switch and all management entries remain available',
    (tester) async {
      await mount(tester, 'contacts', size: const Size(320, 640), scale: 1.3);
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.textContaining('没有找到匹配结果'), findsOneWidget);
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('群组 1'));
      await tester.pumpAndSettle();
      expect(find.text('产品讨论组'), findsOneWidget);
      await tester.tap(find.byTooltip('联系人操作'));
      await tester.pumpAndSettle();
      for (final label in ['创建群组', '通过邀请码入群', '黑名单']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'account sections retain every original route and logout requires confirmation',
    (tester) async {
      final fixture = await mount(
        tester,
        'account',
        size: const Size(320, 640),
        scale: 1.5,
      );
      for (final label in [
        'USDT钱包',
        '会议中心',
        '直播中心',
        '通话记录',
        '我的收藏',
        '邀请好友',
        '编辑资料',
        '修改密码',
        '隐私管理',
        '消息通知',
        '黑名单',
        '帮助与反馈',
        '聊天附件缓存',
        '清除本地数据',
        '关于 Halo',
        '退出登录',
      ]) {
        final scrollable = find.byType(Scrollable).first;
        for (var i = 0; i < 12 && find.text(label).evaluate().isEmpty; i++) {
          await tester.drag(scrollable, const Offset(0, -240));
          await tester.pumpAndSettle();
        }
        await tester.scrollUntilVisible(find.text(label), 200, scrollable: scrollable);
        expect(find.text(label), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (label == '关于 Halo') {
          expect(find.text(AppVersion.label), findsOneWidget);
          expect(find.textContaining('开发预览版'), findsNothing);
          expect(find.textContaining('真机验收'), findsNothing);
        }
      }
      await tester.tap(find.text('退出登录'));
      await tester.pumpAndSettle();
      expect(find.text('确认退出当前账号？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        fixture.adapter.requests.any(
          (request) => request.path.contains('logout'),
        ),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('account confirmation ignores repeated clicks', (tester) async {
    await mount(tester, 'account');
    await tester.scrollUntilVisible(
      find.text('退出登录'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final logout = tester
        .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '退出登录'))
        .onPressed!;
    logout();
    logout();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '退出登录'))
          .onPressed,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old confirmation cannot log out a newly signed in account', (
    tester,
  ) async {
    final fixture = await mount(tester, 'account');
    await tester.scrollUntilVisible(
      find.text('退出登录'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    fixture.vault.generation++;
    fixture.vault.session = session(user: 'new-user');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(fixture.vault.session?.userId, 'new-user');
    expect(
      fixture.adapter.requests.any(
        (request) => request.path.contains('logout'),
      ),
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('discover empty and failure states keep browser reachable', (
    tester,
  ) async {
    await mount(tester, 'discover', empty: true, size: const Size(800, 360));
    expect(find.byTooltip('前往'), findsOneWidget);
    expect(find.textContaining('暂时没有新内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await mount(tester, 'discover', fail: true);
    expect(find.byTooltip('前往'), findsOneWidget);
    expect(find.text('内容暂时无法更新'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('discover still presents configured bundled fallback articles', (
    tester,
  ) async {
    // Keep the fallback branch deterministic: the real asset channel does I/O
    // outside widget tests' fake clock, while its loading indicator animates.
    const path = 'assets/content/discover.json';
    rootBundle.evict(path);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(
        message!.buffer.asUint8List(
          message.offsetInBytes,
          message.lengthInBytes,
        ),
      );
      expect(key, path);
      return ByteData.sublistView(
        Uint8List.fromList(
          utf8.encode(
            jsonEncode([
              {
                'id': 'fixture-local',
                'title': '本地资讯测试内容',
                'category': '使用指南',
                'date': '2026-10-19',
              },
            ]),
          ),
        ),
      );
    });
    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.evict(path);
    });
    await mount(tester, 'discover', empty: true, fallback: true);
    expect(find.text('本地资讯测试内容'), findsOneWidget);
    expect(find.textContaining('暂时没有新内容'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
