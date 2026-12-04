import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/inbox_page.dart';

import 'support/fakes.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(390, 844)]) {
    testWidgets('conversation metadata and empty search fit large text $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = ApiFixture((_) => ok());
      final im = OpenImService(fixture.origins, 2)
        ..ready = true
        ..userId = 'self'
        ..connection = '已连接'
        ..hasMore = false
        ..conversations = [
          ConversationInfo(
            conversationID: 'long-name',
            showName: '工作讨论与非常长的群聊名称',
            latestMsgSendTime: DateTime(
              2025,
              12,
              31,
              18,
            ).millisecondsSinceEpoch,
            latestMsg: Message(
              contentType: 101,
              textElem: TextElem(content: '下一版发布安排已经更新，请大家确认。'),
            ),
            unreadCount: 101,
            recvMsgOpt: 2,
            isPinned: true,
          ),
        ];
      addTearDown(im.dispose);
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: const TextScaler.linear(1.6),
            ),
            child: Scaffold(
              body: SafeArea(child: InboxPage(app: app)),
            ),
          ),
        ),
      );
      expect(find.text('99+'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('完成'));
      await tester.enterText(find.byType(TextField), '不存在的会话');
      await tester.pumpAndSettle();
      expect(find.text('未找到相关会话'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets(
      'conversation selection and destructive confirmation fit $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = ApiFixture((_) => ok());
        final im = OpenImService(fixture.origins, 2)
          ..ready = true
          ..userId = 'self'
          ..connection = '已连接'
          ..hasMore = false
          ..conversations = [
            ConversationInfo(
              conversationID: 'one',
              showName: '产品讨论与很长的群名称',
              unreadCount: 8,
            ),
            ConversationInfo(
              conversationID: 'two',
              showName: '工作群',
              isPinned: true,
            ),
          ];
        final deleted = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(im.sdk.channel, (call) async {
              if (call.method == 'deleteConversationAndDeleteAllMsg') {
                deleted.add(
                  (call.arguments as Map)['conversationID'] as String,
                );
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(im.sdk.channel, null);
          im.dispose();
        });
        final app = AppController(
          api: fixture.api,
          vault: fixture.vault,
          im: im,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: LinkxTheme.light,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: SafeArea(child: InboxPage(app: app)),
              ),
            ),
          ),
        );
        await tester.tap(find.text('编辑'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全选'));
        await tester.pumpAndSettle();
        expect(find.text('已选 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();
        expect(deleted, isEmpty);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(deleted, isEmpty);
        expect(im.conversations, hasLength(2));
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认'));
        await tester.pumpAndSettle();
        expect(deleted, ['one', 'two']);
        expect(im.conversations, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('pinned system notice keeps an ended live', (tester) async {
    final fixture = ApiFixture((options) {
      if (options.uri.path.contains('/front/api/system/notices')) {
        return ok({
          'title': '系统通知',
          'body': '周末场 已结束',
          'phase': 'ended',
          'stream_id': 'live_abc',
          'active_count': 0,
        });
      }
      return ok();
    });
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'self'
      ..connection = '已连接'
      ..hasMore = false;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(body: InboxPage(app: app)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('系统通知'), findsOneWidget);
    expect(find.text('周末场 已结束'), findsOneWidget);
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('周末场 已结束'), findsNothing);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('周末场 已结束'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping system notice opens the readable list', (tester) async {
    final fixture = ApiFixture((options) {
      if (options.uri.path.contains('/front/api/system/notices')) {
        return ok({
          'title': '系统通知',
          'body': '平台维护今晚完成',
          'phase': 'published',
          'notice_id': 12,
          'stream_id': '',
          'active_count': 0,
          'unread_count': 1,
          'items': [
            {
              'id': 12,
              'kind': 'announcement',
              'source': 'platform',
              'phase': 'published',
              'title': '维护通知',
              'body': '平台维护今晚完成',
              'unread': true,
              'created_at': '2026-12-04 20:00:00',
            },
          ],
        });
      }
      return ok();
    });
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'self'
      ..connection = '已连接'
      ..hasMore = false;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(body: InboxPage(app: app)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('平台维护今晚完成'), findsOneWidget);
    await tester.tap(find.text('系统通知'));
    await tester.pumpAndSettle();
    expect(find.text('维护通知'), findsOneWidget);
    expect(find.text('全部已读'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
