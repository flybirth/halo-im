import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_page.dart';
import 'package:linkx_flutter/ui/media_message.dart';
import 'package:linkx_flutter/ui/shared.dart';

import 'support/fakes.dart';

Message row(int index, {bool group = false, int type = 101}) => Message(
  clientMsgID: 'row-$index',
  sendID: 'peer',
  recvID: 'self',
  groupID: group ? 'group' : null,
  senderNickname: '测试用户',
  sendTime: 1792367400000 + index * 1000,
  contentType: type,
  status: 2,
  textElem: TextElem(content: '历史消息 $index'),
);

Future<OpenImService> mountChat(
  WidgetTester tester,
  List<Message> messages, {
  bool group = false,
  Future<Object?> Function(MethodCall call)? native,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fixture = ApiFixture(
    (request) => request.path.endsWith('/group/get_full_join_group_ids')
        ? reply({
            'errCode': 0,
            'data': {
              'equal': false,
              'groupIDs': ['group'],
            },
          })
        : ok(),
  );
  fixture.vault.session = session(user: 'self');
  final im = OpenImService(fixture.origins, 2, imToken: () => 'im-token')
    ..ready = true
    ..userId = 'self';
  final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
  final conversation = ConversationInfo(
    conversationID: 'fixture-chat',
    userID: group ? null : 'peer',
    groupID: group ? 'group' : null,
    conversationType: group ? 3 : 1,
    showName: '聊天测试',
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'getAdvancedHistoryMessageList') {
          return jsonEncode({
            'errCode': 0,
            'isEnd': true,
            'messageList': messages.map((m) => m.toJson()).toList(),
          });
        }
        return native == null ? null : await native(call);
      });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    im.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: LinkxTheme.light,
      home: ChatPage(app: app, conversation: conversation),
    ),
  );
  await tester.pumpAndSettle();
  return im;
}

ScrollController historyController(WidgetTester tester) => tester
    .widget<ListView>(find.byKey(const ValueKey('chat-history')))
    .controller!;

void main() {
  test(
    'incremental insertion updates ACK in place and preserves equal-time order',
    () {
      final history = List.generate(10000, (i) => row(i));
      final ack = row(5000)..isRead = true;
      final updated = upsertMessage(history, ack);
      expect(updated.length, 10000);
      expect(updated[5000], same(ack));
      expect(updated[4999], same(history[4999]));
      expect(history[5000].isRead, isNot(true));
      final delayed = row(10001)..sendTime = history[4999].sendTime! + 1;
      final inserted = upsertMessage(updated, delayed);
      expect(inserted[5000], same(delayed));
      expect(inserted[5001], same(ack));
      final equal = row(10002)..sendTime = delayed.sendTime;
      expect(upsertMessage(inserted, equal)[5001], same(equal));
      final reordered = row(5000)..sendTime = history.first.sendTime! - 1;
      final moved = upsertMessage(inserted, reordered);
      expect(moved.first, same(reordered));
      expect(moved.length, inserted.length);
      expect(moved.where((m) => m.clientMsgID == 'row-5000'), hasLength(1));
    },
  );

  testWidgets(
    '1000 message history remains virtualized and voice state survives insertion',
    (tester) async {
      final messages = List.generate(1000, (i) => row(i));
      messages.last = row(999, type: 103);
      final im = await mountChat(tester, messages);
      expect(find.byType(UserAvatar).evaluate().length, lessThan(30));
      expect(find.text('历史消息 0'), findsNothing);
      final voiceBefore = tester.state(find.byType(VoiceMessageTile));
      im.messages.add(row(1000));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(VoiceMessageTile)), same(voiceBefore));
      expect(find.text('历史消息 1000'), findsOneWidget);
      expect(find.byType(UserAvatar).evaluate().length, lessThan(30));
      final scroll = historyController(tester);
      scroll.jumpTo(700);
      await tester.pumpAndSettle();
      final anchor = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? '')
          .where((text) => text.startsWith('历史消息 '))
          .firstWhere((text) {
            final y = tester.getCenter(find.text(text)).dy;
            return y > 140 && y < 500;
          });
      final anchorY = tester.getCenter(find.text(anchor)).dy;
      im.messages.add(row(1001));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(600));
      expect(tester.getCenter(find.text(anchor)).dy, closeTo(anchorY, .1));
      expect(find.text('历史消息 1001'), findsNothing);
      for (var i = 1002; i < 1005; i++) {
        im.messages.add(
          row(i)..textElem = TextElem(content: '较长的新消息\n第二行\n第三行 $i'),
        );
      }
      // Verify the first rendered frame, not just the eventual settled offset.
      await tester.pump();
      expect(tester.getCenter(find.text(anchor)).dy, closeTo(anchorY, .1));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text(anchor)).dy, closeTo(anchorY, .1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'locally queued send appears before network ACK and ACK does not steal scroll',
    (tester) async {
      final ack = Completer<void>();
      final queued = row(1000)..sendID = 'self';
      await mountChat(
        tester,
        List.generate(1000, (i) => row(i)),
        native: (call) async {
          if (call.method == 'createTextMessage') {
            return jsonEncode(queued.toJson());
          }
          if (call.method == 'sendMessage') {
            await ack.future;
            return jsonEncode({...queued.toJson(), 'status': 2});
          }
          return null;
        },
      );
      final scroll = historyController(tester);
      scroll.jumpTo(700);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '马上显示');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('发送'));
      // Sending deliberately keeps the progress indicator alive. Render real
      // frame steps instead of waiting for all animations to settle.
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(ack.isCompleted, isFalse);
      expect(scroll.offset, closeTo(0, .1));
      expect(find.text('历史消息 1000'), findsOneWidget);
      scroll.jumpTo(400);
      await tester.pump();
      ack.complete();
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(400, .1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'copy and quote menu opens while group permission request is pending',
    (tester) async {
      final permission = Completer<void>();
      await mountChat(
        tester,
        [row(0, group: true)],
        group: true,
        native: (call) async {
          if (call.method == 'getGroupMembersInfo') {
            await permission.future;
            return '[]';
          }
          return null;
        },
      );
      await tester.longPress(find.text('历史消息 0'));
      await tester.pumpAndSettle();
      expect(permission.isCompleted, isFalse);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('引用回复'), findsOneWidget);
      expect(find.text('管理员撤回'), findsNothing);
      await tester.tap(find.text('引用回复'));
      await tester.pumpAndSettle();
      expect(find.text('回复：历史消息 0'), findsOneWidget);
      permission.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
