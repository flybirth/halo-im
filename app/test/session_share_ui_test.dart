import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/session_invite_page.dart';
import 'package:linkx_flutter/ui/session_share_sheet.dart';

import 'support/fakes.dart';

class _InviteFixture {
  final api = ApiFixture((_) => ok());
  late final AppController app;
  final calls = <String>[];
  Completer<String>? pendingSend;
  final message = Message.fromJson({
    'clientMsgID': 'draft',
    'contentType': 110,
    'customElem': {
      'data': '{"customType":220,"meeting_code":"123456789"}',
      'extension': 'linkx.meeting.invite.v1',
      'description': '产品交流会',
    },
  });

  Future<void> init() async {
    await api.vault.save(session());
    final im = OpenImService(api.origins, 2)
      ..ready = true
      ..userId = 'user-a';
    app = AppController(api: api.api, vault: api.vault, im: im)
      ..authenticated = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'getFriendList':
              return jsonEncode([
                {'userID': 'friend-b', 'nickname': '林晓'},
                {'userID': 'friend-c', 'nickname': '陈一 · 设计团队'},
              ]);
            case 'getJoinedGroupList':
              return jsonEncode([
                {'groupID': 'team', 'groupName': '产品设计交流小组', 'status': 0},
              ]);
            case 'checkFriend':
              return '[{"userID":"friend-b","result":1}]';
            case 'getBlacklist':
              return '[]';
            case 'createCustomMessage':
              return jsonEncode({
                'clientMsgID': 'recipient-message',
                'contentType': 110,
                'customElem': {
                  'data': (call.arguments as Map)['data'],
                  'extension': (call.arguments as Map)['extension'],
                  'description': (call.arguments as Map)['description'],
                },
              });
            case 'sendMessage':
              return pendingSend?.future ??
                  '{"clientMsgID":"recipient-message","status":2}';
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
  }

  Widget page() =>
      SessionInvitePage(app: app, message: message, invitationTitle: '产品交流会');
}

Widget _host(Widget child, {double scale = 1}) => RepaintBoundary(
  key: const ValueKey('share-preview'),
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: LinkxTheme.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: child,
  ),
);

Widget _launcher({
  required Future<void> Function() onCopy,
  required Future<void> Function() onInvite,
}) => Builder(
  builder: (context) => Scaffold(
    appBar: AppBar(title: const Text('会议')),
    body: Center(
      child: FilledButton(
        onPressed: () => showSessionShareSheet(
          context: context,
          title: '产品交流会',
          detail: '10月19日 15:20 · 北京时间\n会议号 123 456 789',
          onCopy: onCopy,
          onInvite: onInvite,
        ),
        child: const Text('邀请'),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final entry in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Geist Sans': 'assets/fonts/Geist.ttf',
      'Chakra Petch': 'assets/fonts/ChakraPetch-Medium.ttf',
      'Noto Sans SC': 'assets/fonts/NotoSansSC.ttf',
    }.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load(entry.value))).load();
    }
  });

  void viewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
  }

  testWidgets('opening and dismissing the share sheet has no side effects', (
    tester,
  ) async {
    var copies = 0, invites = 0;
    final clipboardCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method.startsWith('Clipboard.')) {
            clipboardCalls.add(call.method);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      _host(
        _launcher(
          onCopy: () async {
            copies++;
          },
          onInvite: () async {
            invites++;
          },
        ),
      ),
    );
    await tester.tap(find.text('邀请'));
    await tester.pumpAndSettle();
    expect(find.text('发送给好友或群'), findsOneWidget);
    expect(find.text('复制邀请信息'), findsOneWidget);
    expect(copies + invites, 0);
    expect(clipboardCalls, isEmpty);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(copies + invites, 0);
  });

  for (final invite in [true, false]) {
    testWidgets(
      '${invite ? 'invite' : 'copy'} waits for sheet removal and invokes only one action',
      (tester) async {
        var copies = 0, invites = 0;
        Future<void> selected(bool action) async {
          expect(find.text('分享邀请'), findsNothing);
          action ? invites++ : copies++;
        }

        await tester.pumpWidget(
          _host(
            _launcher(
              onCopy: () => selected(false),
              onInvite: () => selected(true),
            ),
          ),
        );
        await tester.tap(find.text('邀请'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(invite ? '发送给好友或群' : '复制邀请信息'));
        expect(copies + invites, 0);
        await tester.pumpAndSettle();
        expect(copies, invite ? 0 : 1);
        expect(invites, invite ? 1 : 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('share action failure is visible and does not retry', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      _host(
        _launcher(
          onCopy: () async {
            attempts++;
            throw StateError('private diagnostic not for customers');
          },
          onInvite: () async {},
        ),
      ),
    );
    await tester.tap(find.text('邀请'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制邀请信息'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('private diagnostic'), findsNothing);
    expect(attempts, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'contact picker uses text tabs and searchable unchatted contacts',
    (tester) async {
      final f = _InviteFixture();
      await f.init();
      await tester.pumpWidget(_host(f.page()));
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedButton<bool>), findsNothing);
      expect(find.text('林晓'), findsOneWidget);
      await tester.tap(find.text('群聊'));
      await tester.pumpAndSettle();
      expect(find.text('产品设计交流小组'), findsOneWidget);
      expect(find.text('林晓'), findsNothing);
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.text('没有找到匹配的联系人'), findsOneWidget);
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('产品设计交流小组'), findsOneWidget);
      expect(f.calls, isNot(contains('sendMessage')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'confirmed in-flight send prevents duplicate taps and route pop',
    (tester) async {
      final f = _InviteFixture();
      await f.init();
      f.pendingSend = Completer<String>();
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => f.page()),
                ),
                child: const Text('打开联系人'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开联系人'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('林晓'));
      await tester.pumpAndSettle();
      expect(f.calls, isNot(contains('sendMessage')));
      await tester.tap(find.text('确认'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(f.calls.where((call) => call == 'sendMessage').length, 1);
      await tester.tap(find.text('林晓'));
      await tester.pump();
      final pageContext = tester.element(find.byType(SessionInvitePage));
      await Navigator.of(pageContext).maybePop();
      await tester.pump();
      expect(find.byType(SessionInvitePage), findsOneWidget);
      expect(f.calls.where((call) => call == 'sendMessage').length, 1);
      f.pendingSend!.complete('{"clientMsgID":"recipient-message","status":2}');
      await tester.pumpAndSettle();
      expect(find.byType(SessionInvitePage), findsNothing);
      expect(find.text('邀请已发送'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'share sheet small-screen large-text golden keeps both actions reachable',
    (tester) async {
      viewport(tester, const Size(320, 568));
      var copies = 0;
      await tester.pumpWidget(
        _host(
          _launcher(
            onCopy: () async {
              copies++;
            },
            onInvite: () async {},
          ),
          scale: 1.8,
        ),
      );
      await tester.tap(find.text('邀请'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('share-preview')),
        matchesGoldenFile('goldens/session-share-small-large-text.png'),
      );
      await tester.ensureVisible(find.text('复制邀请信息'));
      await tester.tap(find.text('复制邀请信息'));
      await tester.pumpAndSettle();
      expect(copies, 1);
    },
  );

  for (final small in [false, true]) {
    testWidgets(
      'contact picker ${small ? 'small large-text keyboard' : 'phone'} golden',
      (tester) async {
        viewport(tester, small ? const Size(320, 568) : const Size(390, 844));
        final f = _InviteFixture();
        await f.init();
        await tester.pumpWidget(_host(f.page(), scale: small ? 1.8 : 1));
        await tester.pumpAndSettle();
        if (small) {
          await tester.tap(find.byType(TextField));
          tester.view.viewInsets = const FakeViewPadding(bottom: 200);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const ValueKey('share-preview')),
          matchesGoldenFile(
            'goldens/session-invite-${small ? 'small-large-text' : 'phone'}.png',
          ),
        );
        expect(f.calls, isNot(contains('sendMessage')));
      },
    );
  }
}
