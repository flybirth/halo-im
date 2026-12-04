import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_page.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<Map<String, dynamic>?>> mount(
    WidgetTester tester, {
    int? roleLevel,
    bool single = false,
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
    final conversation = single
        ? ConversationInfo(
            conversationID: 'si_peer_self',
            userID: 'peer',
            conversationType: 1,
            showName: '私聊',
          )
        : ConversationInfo(
            conversationID: 'sg_group',
            groupID: 'group',
            conversationType: 3,
            showName: '测试群',
          );
    final sent = <Map<String, dynamic>?>[null];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          final args = call.arguments is Map
              ? Map<String, dynamic>.from(call.arguments as Map)
              : <String, dynamic>{};
          switch (call.method) {
            case 'getAdvancedHistoryMessageList':
              return jsonEncode({
                'errCode': 0,
                'isEnd': true,
                'messageList': <Object?>[],
              });
            case 'getGroupsInfo':
              return jsonEncode([
                {'groupID': 'group', 'status': 0},
              ]);
            case 'getGroupMembersInfo':
              if (roleLevel == null) return jsonEncode(<Object?>[]);
              return jsonEncode([
                {
                  'groupID': 'group',
                  'userID': 'self',
                  'roleLevel': roleLevel,
                  'nickname': '我',
                },
              ]);
            case 'getGroupMemberList':
              expect(args['filter'], 0);
              expect(args['count'], 500);
              return jsonEncode([
                {'groupID': 'group', 'userID': 'self', 'nickname': '我'},
                {'groupID': 'group', 'userID': 'peer', 'nickname': '张三'},
              ]);
            case 'createTextAtMessage':
              sent[0] = args;
              return jsonEncode({
                'clientMsgID': 'mention-id',
                'sendID': 'self',
                'groupID': 'group',
                'sessionType': 3,
                'contentType': 106,
                'status': 1,
                'atTextElem': {
                  'text': args['text'],
                  'atUserList': args['atUserIDList'],
                  'atUsersInfo': args['atUserInfoList'],
                },
              });
            case 'sendMessage':
              final message = Map<String, dynamic>.from(args['message'] as Map);
              return jsonEncode({...message, 'status': 2});
            default:
              return null;
          }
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
    return sent;
  }

  String composerText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> replaceComposer(WidgetTester tester, String text) async {
    final field = find.byType(TextField);
    await tester.showKeyboard(field);
    tester.widget<TextField>(field).controller!.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    await tester.pump();
  }

  testWidgets('typing @ lists members when the role lookup has no row', (
    tester,
  ) async {
    final sent = await mount(tester, roleLevel: null);
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '@');
    await tester.pumpAndSettle();
    expect(find.text('当前已不在群内，或群权限加载失败'), findsNothing);
    expect(find.text('@所有人'), findsNothing);
    expect(find.text('我'), findsNothing);
    expect(find.text('张三'), findsOneWidget);
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    expect(composerText(tester), '@张三 ');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    final message = sent.single;
    expect(message, isNotNull);
    expect(message!['text'], '@张三 ');
    expect(message['atUserIDList'], ['peer']);
    final info = (message['atUserInfoList'] as List).single as Map;
    expect(info['atUserID'], 'peer');
    expect(info['groupNickname'], '张三');
    expect(tester.takeException(), isNull);
  });

  testWidgets('attachment menu still lists members when role lookup fails', (
    tester,
  ) async {
    await mount(tester, roleLevel: null);
    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attachment-mention')));
    await tester.pumpAndSettle();
    expect(find.text('当前已不在群内，或群权限加载失败'), findsNothing);
    expect(find.text('张三'), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索群昵称',
      ),
      '张',
    );
    await tester.pump();
    expect(find.text('张三'), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索群昵称',
      ),
      '不存在',
    );
    await tester.pump();
    expect(find.text('张三'), findsNothing);
    expect(find.text('没有匹配的群成员，可点搜索在全群查找'), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索群昵称',
      ),
      '张',
    );
    await tester.pump();
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    expect(composerText(tester), '@张三 ');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an administrator can still mention everyone', (tester) async {
    await mount(tester, roleLevel: 60);
    await tester.enterText(find.byType(TextField), '@');
    await tester.pumpAndSettle();
    expect(find.text('@所有人'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an email-like @ and a private chat do not open members', (
    tester,
  ) async {
    await mount(tester, roleLevel: 20);
    await replaceComposer(tester, 'a');
    await replaceComposer(tester, 'a@');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('选择提醒对象'), findsNothing);
    expect(composerText(tester), 'a@');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    await mount(tester, single: true);
    await tester.enterText(find.byType(TextField), '@');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('选择提醒对象'), findsNothing);
    expect(composerText(tester), '@');
    expect(tester.takeException(), isNull);
  });

  testWidgets('typing @ after a space opens members', (tester) async {
    await mount(tester, roleLevel: 20);
    await replaceComposer(tester, '你好 ');
    await replaceComposer(tester, '你好 @');
    await tester.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('@所有人'), findsNothing);
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    expect(composerText(tester), '你好 @张三 ');
    expect(tester.takeException(), isNull);
  });
}
