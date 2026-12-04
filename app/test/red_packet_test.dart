import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/custom_messages.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/im/ordinary_packets.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/account_page.dart';
import 'package:linkx_flutter/ui/red_packet.dart';
import 'package:linkx_flutter/ui/wallet_page.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('send validation matches WeChat-style USDT bounds', () {
    expect(
      packetSendError(kind: 'single', amount: '1.00', shares: 1, group: false),
      isNull,
    );
    expect(
      packetSendError(kind: 'random', amount: '10', shares: 5, group: true),
      isNull,
    );
    expect(
      packetSendError(kind: 'equal', amount: '0.01', shares: 3, group: true),
      isNull,
    );
    expect(
      packetSendError(kind: 'single', amount: '0', shares: 1, group: false),
      isNotNull,
    );
    expect(
      packetSendError(
        kind: 'single',
        amount: '200.01',
        shares: 1,
        group: false,
      ),
      isNotNull,
    );
    expect(
      packetSendError(kind: 'random', amount: '1', shares: 101, group: true),
      isNotNull,
    );
    expect(
      packetSendError(kind: 'single', amount: '1', shares: 1, group: true),
      isNotNull,
    );
  });

  test('custom packet cards are recognized', () {
    final message = Message(
      contentType: 110,
      customElem: CustomElem(
        data: jsonEncode({
          'type': 'ordinary_red_packet',
          'packet_id': 'ab' * 16,
          'greeting': '恭喜发财，大吉大利',
        }),
      ),
    );
    expect(customKind(customData(message)), 'packet');
    expect(ordinaryPacketCard(message)?['packet_id'], 'ab' * 16);
    expect(messageSummary(message), '[USDT红包]');
  });

  testWidgets('account opens USDT wallet', (tester) async {
    final fixture = ApiFixture((options) {
      if (options.path.endsWith('/user/profile')) {
        return ok({'nickname': '林小溪', 'registration_no': '1234567890'});
      }
      if (options.path.endsWith('/ordinary-packets/balance')) {
        return ok({'balance': '12.50', 'currency': 'USDT'});
      }
      if (options.path.endsWith('/mines/history')) {
        return ok({
          'balance': '12.50',
          'total': 1,
          'rows': [
            {
              'kind': 'ordinary_receive',
              'delta': '2.00',
              'created_at': '2026-12-04 08:00:00',
            },
          ],
        });
      }
      return ok({});
    });
    fixture.vault.session = session();
    final im = OpenImService(fixture.origins, 2)..ready = true;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(body: AccountPage(app: app)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('USDT钱包'), findsOneWidget);
    await tester.tap(find.text('USDT钱包'));
    await tester.pumpAndSettle();
    expect(find.byType(UsdtWalletPage), findsOneWidget);
    expect(find.text('12.50 USDT'), findsOneWidget);
    expect(find.text('领取红包'), findsOneWidget);
  });

  testWidgets('send form shows USDT deduction', (tester) async {
    final fixture = ApiFixture((options) {
      if (options.path.endsWith('/ordinary-packets/balance')) {
        return ok({'balance': '88.00', 'currency': 'USDT'});
      }
      return ok({});
    });
    fixture.vault.session = session();
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'user-a';
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: SendRedPacketPage(app: app, recipientId: 'peer'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1.50');
    await tester.pump();
    expect(find.text('将扣除 1.50 USDT'), findsOneWidget);
    expect(find.text('可用 88.00 USDT'), findsOneWidget);
  });

  testWidgets('group sends equal shares to the group conversation', (
    tester,
  ) async {
    Map<String, dynamic>? sent;
    final fixture = ApiFixture((options) {
      if (options.path.endsWith('/ordinary-packets/send')) {
        sent = Map<String, dynamic>.from(options.data as Map);
        return ok({'status': 'open'});
      }
      return ok({'balance': '88.00'});
    });
    fixture.vault.session = session();
    final im = OpenImService(fixture.origins, 2)..ready = true;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        home: SendRedPacketPage(
          app: app,
          groupId: 'group-a',
          recipientId: 'peer',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('总金额（USDT）'), findsOneWidget);
    await tester.tap(find.text('等额红包'));
    await tester.enterText(find.byType(TextField).at(0), '1.50');
    await tester.enterText(find.byType(TextField).at(1), '3');
    await tester.pumpAndSettle();
    expect(find.text('将扣除 4.50 USDT'), findsOneWidget);
    final send = find.widgetWithText(FilledButton, '发红包');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sent, containsPair('group_id', 'group-a'));
    expect(sent, containsPair('recipient_id', ''));
    expect(sent, containsPair('kind', 'equal'));
    expect(sent, containsPair('shares', 3));
    expect(sent, containsPair('amount', '1.50'));
  });
  testWidgets('group member opens a packet and sees the claim result', (
    tester,
  ) async {
    const id = 'abababababababababababababababab';
    final packet = {
      'kind': 'random',
      'sender_name': '群成员',
      'greeting': '节日快乐',
      'shares': 1,
    };
    final fixture = ApiFixture((options) {
      if (options.path.endsWith('/ordinary-packets/claim')) {
        expect(options.data, containsPair('packet_id', id));
        return ok({
          ...packet,
          'status': 'filled',
          'claimed': 1,
          'my_amount': '1.25',
          'can_open': false,
        });
      }
      expect(options.queryParameters, containsPair('packet_id', id));
      return ok({...packet, 'status': 'open', 'claimed': 0, 'can_open': true});
    });
    fixture.vault.session = session();
    final im = OpenImService(fixture.origins, 2)..ready = true;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RedPacketCard(
            app: app,
            group: true,
            card: {...packet, 'packet_id': id},
          ),
        ),
      ),
    );
    await tester.tap(find.text('USDT 群红包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开'));
    await tester.pumpAndSettle();
    expect(find.text('1.25 USDT'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('USDT 群红包 · 已领取'), findsOneWidget);
  });
}
