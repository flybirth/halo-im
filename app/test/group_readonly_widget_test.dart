import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_composer.dart';
import 'package:linkx_flutter/ui/chat_page.dart';
import 'package:linkx_flutter/ui/voice_capture.dart';

import 'support/fakes.dart';

class _GroupWidgetIm extends OpenImService {
  _GroupWidgetIm(ApiFixture fixture) : super(fixture.origins, 2);
  GroupAccessState response = GroupAccessState.member;
  bool unavailable = false;
  int sends = 0;

  @override
  Future<GroupAccessState> checkGroupAccess(
    String groupId, {
    bool force = false,
  }) async {
    if (unavailable) throw StateError('fixture unavailable');
    final previous = groupAccess(groupId);
    if (previous == GroupAccessState.left ||
        previous == GroupAccessState.dismissed) {
      return previous;
    }
    recordGroupAccess(groupId, response);
    return response;
  }
}

void main() {
  Future<_GroupWidgetIm> mountChat(
    WidgetTester tester, {
    GroupAccessState state = GroupAccessState.member,
    bool unavailable = false,
    bool failedMessage = false,
    double textScale = 1,
  }) async {
    final fixture = ApiFixture((_) => ok());
    final im = _GroupWidgetIm(fixture)
      ..ready = true
      ..userId = 'self'
      ..response = state
      ..unavailable = unavailable;
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    final conversation = ConversationInfo(
      conversationID: 'sg_group',
      groupID: 'group',
      conversationType: 3,
      showName: '只读验收群',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'getAdvancedHistoryMessageList') {
            return jsonEncode({
              'errCode': 0,
              'isEnd': true,
              'messageList': [
                {
                  'clientMsgID': 'history',
                  'contentType': 101,
                  'sendID': 'self',
                  'groupID': 'group',
                  'recvID': 'group',
                  'sessionType': 3,
                  'status': failedMessage ? 3 : 2,
                  'sendTime': 1792371600000,
                  'textElem': {'content': '保留的历史聊天内容'},
                },
              ],
            });
          }
          if (call.method == 'sendMessage') im.sends++;
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: ChatPage(app: app, conversation: conversation),
      ),
    );
    await tester.pumpAndSettle();
    return im;
  }

  testWidgets('left group shows no messages and no composer', (
    tester,
  ) async {
    final im = await mountChat(
      tester,
      state: GroupAccessState.left,
      failedMessage: true,
    );
    expect(find.text('保留的历史聊天内容'), findsNothing);
    expect(find.text('无法在已退出群聊中发送消息'), findsOneWidget);
    expect(find.byType(ChatComposer), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('重试发送'), findsNothing);
    expect(find.byTooltip('添加附件'), findsNothing);
    expect(im.sends, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'membership event hides focused composer; rejoin keeps draft unsent',
    (tester) async {
      final im = await mountChat(tester);
      await tester.enterText(find.byType(TextField), '尚未发送的草稿');
      expect(tester.testTextInput.isVisible, isTrue);
      im.recordGroupAccess('group', GroupAccessState.left);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('无法在已退出群聊中发送消息'), findsOneWidget);
      im.recordGroupAccess('group', GroupAccessState.member);
      await tester.pumpAndSettle();
      expect(find.byType(ChatComposer), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '尚未发送的草稿',
      );
      expect(im.sends, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'leaving while attachment sheet is open dismisses only that sheet',
    (tester) async {
      final im = await mountChat(tester);
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      expect(find.text('更多功能'), findsOneWidget);
      im.recordGroupAccess('group', GroupAccessState.left);
      await tester.pumpAndSettle();
      expect(find.text('更多功能'), findsNothing);
      expect(find.byType(ChatPage), findsOneWidget);
      expect(find.text('无法在已退出群聊中发送消息'), findsOneWidget);
      expect(im.sends, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dismissed group has readable Chinese state on narrow large-text display',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mountChat(
        tester,
        state: GroupAccessState.dismissed,
        textScale: 1.6,
      );
      expect(find.text('群聊已解散，无法发送消息'), findsOneWidget);
      expect(find.byType(ChatComposer), findsNothing);
      expect(find.text('重新检查'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'membership check failure is not called a departure and can retry',
    (tester) async {
      final im = await mountChat(tester, unavailable: true);
      expect(find.text('暂时无法确认群成员状态，请稍后重试'), findsOneWidget);
      expect(find.text('无法在已退出群聊中发送消息'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      im.unavailable = false;
      await tester.tap(find.text('重新检查'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatComposer), findsOneWidget);
      expect(im.sends, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving removes the voice input without sending a recording', (
    tester,
  ) async {
    final im = await mountChat(tester);
    await tester.tap(find.byTooltip('语音消息'));
    await tester.pumpAndSettle();
    expect(find.byType(VoiceCapture), findsOneWidget);
    im.recordGroupAccess('group', GroupAccessState.left);
    await tester.pumpAndSettle();
    expect(find.byType(VoiceCapture), findsNothing);
    expect(find.byType(ChatComposer), findsNothing);
    expect(im.sends, 0);
    expect(tester.takeException(), isNull);
  });
}
