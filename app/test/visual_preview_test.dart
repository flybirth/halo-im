import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/main.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_page.dart';

import 'support/fakes.dart';

// These screenshots are local Flutter-rendered fixture previews, not evidence
// of a live account, a phone connection or successful server interoperability.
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

  Future<void> preview(WidgetTester tester, {required bool home}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    final im = OpenImService(fixture.origins, 2);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
      ..initializing = false
      ..authenticated = home;
    if (home) {
      fixture.vault.session = session();
      im.connection = '已连接';
      im.conversations = [
        ConversationInfo(
          conversationID: 'fixture-1',
          userID: 'fixture-peer',
          showName: '产品讨论',
          unreadCount: 3,
          isPinned: true,
          latestMsgSendTime: 1718703660000,
          latestMsg: Message(
            contentType: 101,
            textElem: TextElem(content: '新版界面已经准备好了，一起看看。'),
          ),
        ),
        ConversationInfo(
          conversationID: 'fixture-2',
          groupID: 'fixture-group',
          showName: 'Halo 测试群',
          latestMsgSendTime: 1718701260000,
          latestMsg: Message(
            contentType: 101,
            textElem: TextElem(content: '好的，稍后确认。'),
          ),
        ),
      ];
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview'),
        child: LinkxApp(app: app),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/brand/halo-logo.png'),
        tester.element(find.byType(LinkxApp)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    if (home) {
      final navigation = Theme.of(tester.element(find.byType(NavigationBar)))
          .navigationBarTheme;
      expect(navigation.indicatorColor, Colors.transparent);
      expect(
        navigation.iconTheme!.resolve({WidgetState.selected})!.color,
        LinkxTheme.blue,
      );
      expect(
        navigation.labelTextStyle!.resolve({WidgetState.selected})!.color,
        LinkxTheme.blue,
      );
    }
    await expectLater(
      find.byKey(const ValueKey('preview')),
      matchesGoldenFile(
        home ? 'goldens/inbox-phone.png' : 'goldens/login-phone.png',
      ),
    );
  }

  testWidgets('login phone preview', (tester) => preview(tester, home: false));
  testWidgets(
    'inbox phone preview (fixture data)',
    (tester) => preview(tester, home: true),
  );
  testWidgets('chat phone preview (fixture data)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    fixture.vault.session = session(user: 'self');
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'self';
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    final conversation = ConversationInfo(
      conversationID: 'fixture-chat',
      userID: 'peer',
      showName: '林小溪',
      conversationType: 1,
    );
    // The golden displays a same-day 07:50 marker. Use the current local day
    // rather than an absolute epoch that becomes "yesterday" after midnight.
    // This changes fixture data only; date formatting is tested separately.
    final fixtureDay = DateTime.now();
    final fixtureTime = DateTime(
      fixtureDay.year,
      fixtureDay.month,
      fixtureDay.day,
      7,
      50,
    ).millisecondsSinceEpoch;
    final messages = [
      Message(
        clientMsgID: 'm1',
        sendID: 'peer',
        recvID: 'self',
        senderNickname: '林小溪',
        sendTime: fixtureTime,
        contentType: 101,
        status: 2,
        textElem: TextElem(content: '刚看了你发来的方案，细节很清楚。'),
      ),
      Message(
        clientMsgID: 'm2',
        sendID: 'self',
        recvID: 'peer',
        senderNickname: '我',
        sendTime: fixtureTime + 40000,
        contentType: 101,
        status: 2,
        isRead: true,
        textElem: TextElem(content: '太好了，我们下午一起把最后几个细节确认一下。'),
      ),
      Message(
        clientMsgID: 'm3',
        sendID: 'peer',
        recvID: 'self',
        senderNickname: '林小溪',
        sendTime: fixtureTime + 60000,
        contentType: 101,
        status: 2,
        textElem: TextElem(content: '好，三点见 👋'),
      ),
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'getAdvancedHistoryMessageList') {
            return jsonEncode({
              'errCode': 0,
              'isEnd': true,
              'messageList': messages.map((m) => m.toJson()).toList(),
            });
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('chat-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          initialRoute: '/chat',
          routes: {
            '/': (_) => const Scaffold(),
            '/chat': (_) => ChatPage(app: app, conversation: conversation),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('chat-preview')),
      matchesGoldenFile('goldens/chat-phone.png'),
    );
    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('chat-preview')),
      matchesGoldenFile('goldens/chat-actions-phone.png'),
    );
    await tester.tap(find.byTooltip('关闭附件面板'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '好，下午见');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('chat-preview')),
      matchesGoldenFile('goldens/chat-compose-phone.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
