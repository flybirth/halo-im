import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/ui/favorites_page.dart';

import 'support/fakes.dart';

// Offline malformed legacy-data fixture. No real account or server request.
void main() {
  Future<ApiFixture> mountFavorites(
    WidgetTester tester,
    Handler handler,
  ) async {
    final fixture = ApiFixture(handler)..vault.session = session();
    final im = OpenImService(fixture.origins, 2);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    addTearDown(() {
      app.calls.dispose();
      im.dispose();
    });
    await tester.pumpWidget(MaterialApp(home: FavoritesPage(app: app)));
    await tester.pump();
    await tester.pump();
    return fixture;
  }

  testWidgets(
    'old favorite delete confirmation cannot act as the new account',
    (tester) async {
      final fixture = await mountFavorites(
        tester,
        (_) => ok({
          'records': [
            {'id': 'old-owner-favorite', 'content_summary': '合成收藏'},
          ],
          'total': 1,
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      // Keep the old route mounted for the interval before keyed root disposal.
      await fixture.vault.clear();
      fixture.vault.session = session(
        user: 'user-b',
        token: 'business-token-b',
      );
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(
        fixture.adapter.requests.where(
          (row) => row.path.endsWith('/favorite/delete'),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'late original-owner favorite list never renders after session change',
    (tester) async {
      final pending = Completer<ResponseBody>();
      final fixture = await mountFavorites(tester, (_) => pending.future);
      for (
        var attempt = 0;
        attempt < 20 && fixture.adapter.requests.isEmpty;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(fixture.adapter.requests.length, 1);
      await fixture.vault.clear();
      fixture.vault.session = session(user: 'user-b');
      pending.complete(
        ok({
          'records': [
            {'id': 'old-owner', 'content_summary': '过期收藏不可见'},
          ],
          'total': 1,
        }),
      );
      // This stale route is intentionally retained before keyed disposal;
      // its loading animation must not cause another owner's data to apply.
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.text('过期收藏不可见'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'malformed favorite snapshot is rejected without an uncaught tap error',
    (tester) async {
      final fixture = ApiFixture(
        (_) => ok({
          'records': [
            {
              'id': 'synthetic-favorite',
              'sender_name': '合成测试',
              'content_summary': '旧版收藏数据',
              'message_snapshot': {
                'clientMsgID': 'synthetic-message',
                'contentType': '101',
                'textElem': {'content': '合成测试文字'},
              },
            },
          ],
          'total': 1,
        }),
      )..vault.session = session();
      final im = OpenImService(fixture.origins, 2);
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
      addTearDown(() {
        app.calls.dispose();
        im.dispose();
      });
      await tester.pumpWidget(MaterialApp(home: FavoritesPage(app: app)));
      await tester.pumpAndSettle();
      expect(find.text('转发'), findsOneWidget);
      await tester.tap(find.text('转发'));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Malformed historical snapshots must produce user feedback, not an uncaught TypeError',
      );
      expect(find.text('收藏内容无法转发，请从原消息重新收藏'), findsOneWidget);
      expect(find.byType(FavoritesPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
