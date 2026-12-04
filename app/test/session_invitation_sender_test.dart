import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/im/session_invitation_sender.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/session_invite_page.dart';

import 'support/fakes.dart';

class _Harness {
  final fixture = ApiFixture((_) => ok());
  late final OpenImService im;
  late final AppController app;
  late final SessionInvitationSender sender;
  final calls = <MethodCall>[];
  final sentIds = <String>[];
  final events = <Map<String, Object>>[];
  final responses = <String, String>{};
  int created = 0;
  bool friend = true, blocked = false, member = true, failSend = false;
  int groupStatus = 0, role = 20, muteUntil = 0;
  Completer<String>? pendingCheck, pendingCreate, pendingSend;

  static Future<_Harness> create() async {
    final h = _Harness();
    await h.fixture.vault.save(session());
    h.im = OpenImService(h.fixture.origins, 2)
      ..ready = true
      ..userId = 'user-a';
    h.app = AppController(api: h.fixture.api, vault: h.fixture.vault, im: h.im)
      ..authenticated = true;
    h.sender = SessionInvitationSender(
      h.app,
      Message.fromJson({
        'clientMsgID': 'original',
        'contentType': 110,
        'customElem': {
          'extension': 'linkx.meeting.invite.v1',
          'description': '会议邀请测试',
          'data': jsonEncode({
            'protocol': 'linkx.meeting.invite.v1',
            'customType': 220,
            'meeting_code': '123456789',
          }),
        },
      }),
      diagnosticSink: h.events.add,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(h.im.sdk.channel, h.handle);
    addTearDown(() {
      h.sender.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(h.im.sdk.channel, null);
      h.im.dispose();
    });
    return h;
  }

  Future<dynamic> handle(MethodCall call) async {
    calls.add(call);
    if (responses.containsKey(call.method)) return responses[call.method];
    switch (call.method) {
      case 'getFriendList':
        return jsonEncode([
          {'userID': 'friend-b', 'nickname': '未聊过的好友'},
          {'userID': 'user-a', 'nickname': '自己'},
        ]);
      case 'getJoinedGroupList':
        return jsonEncode([
          {'groupID': 'group-c', 'groupName': '我的群', 'status': 0},
          {'groupID': 'closed', 'groupName': '已解散', 'status': 2},
        ]);
      case 'checkFriend':
        return pendingCheck?.future ??
            jsonEncode([
              {'userID': 'friend-b', 'result': friend ? 1 : 0},
            ]);
      case 'getBlacklist':
        return jsonEncode(
          blocked
              ? [
                  {'userID': 'friend-b'},
                ]
              : [],
        );
      case 'getGroupMembersInfo':
        return jsonEncode(
          member
              ? [
                  {
                    'groupID': 'group-c',
                    'userID': 'user-a',
                    'roleLevel': role,
                    'muteEndTime': muteUntil,
                  },
                ]
              : [],
        );
      case 'getGroupsInfo':
        return jsonEncode([
          {'groupID': 'group-c', 'status': groupStatus},
        ]);
      case 'createForwardMessage':
        // Reproduce the installed Flutter wrapper's parsing of an empty
        // native forward result. New invitations must never invoke this API.
        return '';
      case 'createCustomMessage':
        created++;
        return pendingCreate?.future ??
            jsonEncode({
              'clientMsgID': 'recipient-$created',
              'contentType': 110,
              'customElem': {
                'data': (call.arguments as Map)['data'],
                'extension': (call.arguments as Map)['extension'],
                'description': (call.arguments as Map)['description'],
              },
            });
      case 'sendMessage':
        final outgoing = (call.arguments as Map)['message'] as Map;
        sentIds.add(outgoing['clientMsgID'] as String);
        if (failSend) {
          throw PlatformException(code: 'send_failed', message: '发送失败，请重试');
        }
        return pendingSend?.future ?? jsonEncode({...outgoing, 'status': 2});
    }
    return null;
  }

  Future<InvitationRecipient> recipient({bool group = false}) async =>
      (await sender.load()).firstWhere((row) => row.group == group);
  bool get sent => calls.any((call) => call.method == 'sendMessage');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('address book includes unchatted friends and joined groups, not self or dissolved groups', () async {
    final h = await _Harness.create();
    expect(h.im.conversations, isEmpty);
    final rows = await h.sender.load();
    expect(rows.map((row) => row.id), ['friend-b', 'group-c']);
    expect((h.calls.first.arguments as Map)['filterBlack'], true);
  });

  test('empty native forward result reproduces parser error but new invitation uses custom creation', () async {
    final h = await _Harness.create();
    await expectLater(
      h.im.sdk.messageManager.createForwardMessage(message: h.sender.message),
      throwsA(isA<FormatException>()),
    );
    h.calls.clear();
    await h.sender.send(await h.recipient());
    expect(h.calls.any((call) => call.method == 'createForwardMessage'), false);
    final create =
        h.calls
                .singleWhere((call) => call.method == 'createCustomMessage')
                .arguments
            as Map;
    expect(create['data'], h.sender.message.customElem!.data);
    expect(create['extension'], h.sender.message.customElem!.extension);
    expect(create['description'], h.sender.message.customElem!.description);
    expect(h.sentIds, ['recipient-1']);
    expect(h.events.last['outcome'], 'success');
    expect(h.events.last['stage'], 'inviteAcknowledge');
  });

  for (final entry in {
    'checkFriend': 'inviteFriendCheck',
    'getBlacklist': 'inviteBlacklist',
    'createCustomMessage': 'inviteCreate',
  }.entries) {
    test(
      'malformed ${entry.key} fails closed with safe stage diagnostics before send',
      () async {
        final h = await _Harness.create();
        final recipient = await h.recipient();
        h.responses[entry.key] = '';
        await expectLater(
          h.sender.send(recipient),
          throwsA(isA<FormatException>()),
        );
        expect(h.sent, false);
        expect(h.events.last['stage'], entry.value);
        expect(h.events.last['category'], 'response_parse');
        final encoded = jsonEncode(h.events);
        for (final private in [
          'friend-b',
          'user-a',
          '123456789',
          '会议邀请测试',
          'business-token',
        ]) {
          expect(encoded, isNot(contains(private)));
        }
      },
    );
  }

  test('missing native custom message identity never reaches send', () async {
    final h = await _Harness.create();
    final recipient = await h.recipient();
    h.responses['createCustomMessage'] = jsonEncode({
      'contentType': 110,
      'customElem': h.sender.message.customElem!.toJson(),
    });
    await expectLater(h.sender.send(recipient), throwsA(isA<ApiError>()));
    expect(h.sent, false);
    expect(h.events.last['stage'], 'inviteCreate');
  });

  test('malformed send acknowledgement is recorded as uncertain send and is not auto-retried', () async {
    final h = await _Harness.create();
    final recipient = await h.recipient();
    h.responses['sendMessage'] = '';
    await expectLater(
      h.sender.send(recipient),
      throwsA(isA<FormatException>()),
    );
    expect(h.calls.where((call) => call.method == 'sendMessage'), hasLength(1));
    expect(h.events.last['stage'], 'inviteSend');
    expect(h.events.last['category'], 'response_parse');
    h.responses.remove('sendMessage');
    await h.sender.send(recipient);
    final ids = h.calls
        .where((call) => call.method == 'sendMessage')
        .map(
          (call) => ((call.arguments as Map)['message'] as Map)['clientMsgID'],
        );
    expect(ids, ['recipient-1', 'recipient-1']);
  });

  test(
    'friend invitation preserves legacy custom contract and sends only once',
    () async {
      final h = await _Harness.create();
      final recipient = await h.recipient();
      await h.sender.send(recipient);
      final args = h.calls.last.arguments as Map;
      expect(args['userID'], 'friend-b');
      expect(args['groupID'], anyOf(null, ''));
      final message = args['message'] as Map;
      expect(
        jsonDecode(
          (message['customElem'] as Map)['data'] as String,
        )['customType'],
        220,
      );
      expect(message['contentType'], 110);
      await expectLater(h.sender.send(recipient), throwsA(isA<ApiError>()));
      expect(h.sentIds, ['recipient-1']);
    },
  );

  test(
    'group membership and speaking permissions are checked before sending',
    () async {
      final h = await _Harness.create();
      await h.sender.send(await h.recipient(group: true));
      final methods = h.calls.map((call) => call.method).toList();
      expect(
        methods,
        containsAllInOrder([
          'getGroupMembersInfo',
          'getGroupsInfo',
          'createCustomMessage',
          'sendMessage',
        ]),
      );
      expect((h.calls.last.arguments as Map)['groupID'], 'group-c');
    },
  );

  for (final condition in [
    'not-friend',
    'blocked',
    'removed',
    'all-muted',
    'member-muted',
    'dissolved',
  ]) {
    test(
      '$condition refuses an invitation without creating or sending a message',
      () async {
        final h = await _Harness.create();
        final group = !['not-friend', 'blocked'].contains(condition);
        final recipient = await h.recipient(group: group);
        switch (condition) {
          case 'not-friend':
            h.friend = false;
          case 'blocked':
            h.blocked = true;
          case 'removed':
            h.member = false;
          case 'all-muted':
            h.groupStatus = 3;
          case 'member-muted':
            h.muteUntil = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
          case 'dissolved':
            h.groupStatus = 2;
        }
        await expectLater(h.sender.send(recipient), throwsA(isA<ApiError>()));
        expect(h.sent, false);
        expect(h.created, 0);
      },
    );
  }

  test('failed send stays retryable with same message ID, different recipient gets new ID', () async {
    final h = await _Harness.create();
    final rows = await h.sender.load();
    h.failSend = true;
    await expectLater(
      h.sender.send(rows.first),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      h.sender.send(rows.first),
      throwsA(isA<PlatformException>()),
    );
    h.failSend = false;
    await h.sender.send(rows.last);
    expect(h.sentIds, ['recipient-1', 'recipient-1', 'recipient-2']);
  });

  test(
    'late permission response after account change cannot continue sending',
    () async {
      final h = await _Harness.create();
      final recipient = await h.recipient();
      h.pendingCheck = Completer<String>();
      final pending = h.sender.send(recipient);
      final assertion = expectLater(pending, throwsA(isA<ApiError>()));
      await Future<void>.delayed(Duration.zero);
      await h.fixture.vault.clear();
      await h.fixture.vault.save(session(user: 'new-user'));
      h.pendingCheck!.complete(
        jsonEncode([
          {'userID': 'friend-b', 'result': 1},
        ]),
      );
      await assertion;
      expect(h.sent, false);
      expect(h.created, 0);
    },
  );

  test(
    'dispose while creating message cannot send it to a new context',
    () async {
      final h = await _Harness.create();
      final recipient = await h.recipient();
      h.pendingCreate = Completer<String>();
      final pending = h.sender.send(recipient);
      final assertion = expectLater(pending, throwsA(isA<ApiError>()));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(h.created, 1);
      h.sender.dispose();
      h.pendingCreate!.complete(
        jsonEncode({'clientMsgID': 'late', 'contentType': 110}),
      );
      await assertion;
      expect(h.sent, false);
    },
  );

  test('concurrent double-send cannot issue a second native send', () async {
    final h = await _Harness.create();
    final recipient = await h.recipient();
    h.pendingSend = Completer<String>();
    final first = h.sender.send(recipient);
    await expectLater(h.sender.send(recipient), throwsA(isA<ApiError>()));
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    h.pendingSend!.complete(
      jsonEncode({'clientMsgID': 'recipient-1', 'status': 2}),
    );
    await first;
    expect(h.sentIds, ['recipient-1']);
  });

  testWidgets(
    'picker asks confirmation, keeps failures visible, then closes on confirmed success',
    (tester) async {
      final h = await _Harness.create();
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SessionInvitePage(
                      app: h.app,
                      message: h.sender.message,
                      invitationTitle: '产品讨论',
                    ),
                  ),
                ),
                child: const Text('邀请'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('邀请'));
      await tester.pumpAndSettle();
      expect(find.text('未聊过的好友'), findsOneWidget);
      await tester.tap(find.text('未聊过的好友'));
      await tester.pumpAndSettle();
      expect(find.textContaining('“产品讨论”邀请发送给“未聊过的好友”'), findsOneWidget);
      expect(h.sent, false);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(h.sent, false);
      h.failSend = true;
      await tester.tap(find.text('未聊过的好友'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionInvitePage), findsOneWidget);
      expect(find.text('邀请已发送'), findsNothing);
      h.failSend = false;
      await tester.tap(find.text('未聊过的好友'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionInvitePage), findsNothing);
      expect(find.text('邀请已发送'), findsOneWidget);
      expect(h.sentIds, ['recipient-1', 'recipient-1']);
      expect(tester.takeException(), isNull);
    },
  );
}
