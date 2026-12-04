import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/account_page.dart';
import 'package:linkx_flutter/ui/contacts_page.dart';
import 'package:linkx_flutter/ui/discover_page.dart';

import 'support/fakes.dart';

// Deterministic transport/SDK fixtures; never touches a live account.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ({ApiFixture fixture, OpenImService im, AppController app}) create(
    Handler handler, {
    Future<dynamic> Function(MethodCall)? native,
  }) {
    final fixture = ApiFixture(handler)..vault.session = session();
    final im = OpenImService(fixture.origins, 2)..ready = true;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      im.sdk.channel,
      native ?? (_) async => null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
      ..appConfig['discover_fallback_enabled'] = 0;
    return (fixture: fixture, im: im, app: app);
  }

  Future<void> mount(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(body: page),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 20 && !ready(); attempt++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue, reason: 'Expected asynchronous fixture response');
  }

  testWidgets(
    'discover publishes available news without waiting for slow apps or ads',
    (tester) async {
      final apps = Completer<ResponseBody>(), ads = Completer<ResponseBody>();
      final state = create((options) {
        if (options.path.endsWith('/apps')) return apps.future;
        if (options.path.endsWith('/ads')) return ads.future;
        return ok([
          {'title': '已到达的资讯', 'source': '产品动态'},
        ]);
      });
      await mount(tester, DiscoverPage(app: state.app));
      await until(tester, () => find.text('已到达的资讯').evaluate().isNotEmpty);
      expect(find.text('已到达的资讯'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(state.fixture.adapter.requests.length, 3);
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pump();
      expect(
        state.fixture.adapter.requests.length,
        3,
        reason: 'Refresh reuses the in-flight batch',
      );
      apps.complete(ok([]));
      ads.complete(ok([]));
      await tester.pumpAndSettle();
      await refresh;
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'discover renders only visible news rows and can reach the last item',
    (tester) async {
      final state = create(
        (options) => ok(
          options.path.endsWith('/news')
              ? List.generate(
                  400,
                  (index) => {'title': '资讯 $index', 'source': '产品动态'},
                )
              : [],
        ),
      );
      await mount(tester, DiscoverPage(app: state.app));
      await tester.pumpAndSettle();
      expect(find.text('400 篇内容'), findsOneWidget);
      final built = find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data ?? '').startsWith('资讯 '),
      );
      expect(
        built.evaluate().length,
        lessThan(20),
        reason: 'Off-screen cards must not build eagerly',
      );
      expect(find.text('资讯 399'), findsNothing);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('资讯 399'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'discover refresh failure retains old news and accepts successful apps',
    (tester) async {
      var refreshing = false;
      final state = create((options) {
        if (options.path.endsWith('/news')) {
          return refreshing
              ? reply({'code': 500, 'message': '资讯暂不可用'})
              : ok([
                  {'title': '已有资讯'},
                ]);
        }
        if (options.path.endsWith('/apps') && refreshing) {
          return ok([
            {'name': '已更新的服务'},
          ]);
        }
        return ok([]);
      });
      await mount(tester, DiscoverPage(app: state.app));
      await tester.pumpAndSettle();
      refreshing = true;
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      await refresh;
      expect(find.text('已有资讯'), findsOneWidget);
      expect(find.text('已更新的服务'), findsOneWidget);
      expect(find.text('内容暂时无法更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'discover ignores late success and failure after the page is removed',
    (tester) async {
      final pending = <Completer<ResponseBody>>[];
      final state = create((_) {
        final result = Completer<ResponseBody>();
        pending.add(result);
        return result.future;
      });
      await mount(tester, DiscoverPage(app: state.app));
      await until(tester, () => pending.length == 3);
      expect(pending.length, 3);
      await tester.pumpWidget(const SizedBox());
      pending[0].complete(
        ok([
          {'name': '过期的服务'},
        ]),
      );
      pending[1].complete(reply({'code': 500, 'message': '延迟失败'}));
      pending[2].complete(ok([]));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('contacts collapse a burst during load to one trailing refresh', (
    tester,
  ) async {
    final first = Completer<String>();
    var friendReads = 0, groupReads = 0;
    final state = create(
      (_) => ok([]),
      native: (call) async {
        if (call.method == 'getFriendList') {
          friendReads++;
          if (friendReads == 1) return first.future;
          return jsonEncode([
            {'userID': 'friend-a', 'nickname': '更新后的好友'},
          ]);
        }
        if (call.method == 'getJoinedGroupList') {
          groupReads++;
          return '[]';
        }
        return null;
      },
    );
    await mount(tester, ContactsPage(app: state.app));
    for (var index = 0; index < 50; index++) {
      state.im.socialChanges.add(null);
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(friendReads, 1);
    expect(groupReads, 1);
    first.complete(
      jsonEncode([
        {'userID': 'friend-a', 'nickname': '已有好友'},
      ]),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('已有好友'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(friendReads, 2);
    expect(groupReads, 2);
    expect(find.text('更新后的好友'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(friendReads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'contacts refresh failure keeps the current rows and queued disposal is safe',
    (tester) async {
      var fail = false;
      final state = create(
        (_) => ok([]),
        native: (call) async {
          if (fail) throw PlatformException(code: 'offline', message: '网络不可用');
          if (call.method == 'getFriendList') {
            return jsonEncode([
              {'userID': 'friend-a', 'nickname': '保留的好友'},
            ]);
          }
          return '[]';
        },
      );
      await mount(tester, ContactsPage(app: state.app));
      await tester.pumpAndSettle();
      fail = true;
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      await refresh;
      expect(find.text('保留的好友'), findsOneWidget);
      expect(find.text('暂时无法刷新，已保留现有列表'), findsOneWidget);
      state.im.socialChanges.add(null);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('account old profile response cannot overwrite a newer refresh', (
    tester,
  ) async {
    final old = Completer<ResponseBody>();
    var reads = 0;
    final state = create(
      (_) => ++reads == 1 ? old.future : ok({'nickname': '最新昵称'}),
    );
    await mount(tester, AccountPage(app: state.app));
    await until(tester, () => reads == 1);
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    await refresh;
    expect(find.text('最新昵称'), findsOneWidget);
    old.complete(ok({'nickname': '过期昵称'}));
    await tester.pumpAndSettle();
    expect(find.text('最新昵称'), findsOneWidget);
    expect(find.text('过期昵称'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('account pending response is ignored after disposal', (
    tester,
  ) async {
    final pending = Completer<ResponseBody>();
    final state = create((_) => pending.future);
    await mount(tester, AccountPage(app: state.app));
    await until(tester, () => state.fixture.adapter.requests.isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    pending.complete(reply({'code': 500, 'message': '延迟失败'}));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
