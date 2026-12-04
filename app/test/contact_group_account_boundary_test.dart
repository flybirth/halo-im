import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/message_actions.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/im/social_service.dart';
import 'package:linkx_flutter/ui/conversation_tools.dart';
import 'package:linkx_flutter/ui/social_pages.dart';

import 'support/fakes.dart';

class _Fixture {
  _Fixture() {
    api = ApiFixture((request) async {
      await beforeHttp?.call(request.path);
      if (request.path.endsWith('/group/get_full_join_group_ids')) {
        return reply({
          'errCode': 0,
          'data': {
            'equal': false,
            'groupIDs': joined ? ['group'] : <String>[],
          },
        });
      }
      return ok({
        'user_id': 'peer',
        'nickname': '测试联系人',
        'group_profile_visible': profileVisible,
        'can_add_from_group': true,
      });
    })..vault.session = session();
    im = OpenImService(api.origins, 2, imToken: () => 'fixture-im-token')
      ..ready = true
      ..userId = 'user-a';
    app = AppController(api: api.api, vault: api.vault, im: im)
      ..authenticated = true;
    messenger.setMockMethodCallHandler(im.sdk.channel, native);
    addTearDown(() {
      messenger.setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
      app.dispose();
    });
  }

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late final ApiFixture api;
  late final OpenImService im;
  late final AppController app;
  final calls = <String>[];
  final writes = <String>[];
  final sentArguments = <Map>[];
  Future<void> Function(String method, Map args)? before;
  Future<void> Function(String path)? beforeHttp;
  bool joined = true, blocked = false, wrongTarget = false;
  bool profileVisible = true, wrongFriend = false;
  int friendResult = 1;
  String? sendError;
  Map<String, dynamic> ack = {};

  ConversationInfo get group => ConversationInfo(
    conversationID: 'sg_group',
    groupID: 'group',
    conversationType: 3,
    showName: '测试群',
  );
  ConversationInfo get peer => ConversationInfo(
    conversationID: 'si_user-a_peer',
    userID: 'peer',
    conversationType: 1,
    showName: '测试联系人',
  );
  Message get source => Message.fromJson({
    'clientMsgID': 'source-id',
    'serverMsgID': 'source-server',
    'sendID': 'source-sender',
    'groupID': 'old-source-group',
    'contentType': 101,
    'status': 2,
    'textElem': {'content': 'retained history'},
  });

  Future<dynamic> native(MethodCall call) async {
    calls.add(call.method);
    final args = call.arguments is Map
        ? call.arguments as Map
        : <String, dynamic>{};
    final actor = im.userId;
    if ([
      'sendMessage',
      'deleteFriend',
      'addBlacklist',
      'removeBlacklist',
      'addFriend',
    ].contains(call.method)) {
      writes.add('${call.method}:$actor');
    }
    if (call.method == 'sendMessage') sentArguments.add(args);
    await before?.call(call.method, args);
    switch (call.method) {
      case 'createForwardMessage':
        return jsonEncode({
          'clientMsgID': 'new-forward-id',
          'contentType': 101,
          'status': 1,
          'sendID': im.userId,
          'textElem': {'content': 'retained history'},
        });
      case 'sendMessage':
        if (sendError != null) throw PlatformException(code: sendError!);
        return jsonEncode({
          ...Map<String, dynamic>.from(args['message'] as Map),
          'sendID': actor,
          'recvID': args['userID'],
          'groupID': args['groupID'],
          'status': 2,
          ...ack,
        });
      case 'checkFriend':
        return jsonEncode([
          {'userID': wrongFriend ? 'other' : 'peer', 'result': friendResult},
        ]);
      case 'getBlacklist':
        return jsonEncode(
          blocked
              ? [
                  {'userID': 'peer', 'nickname': '测试联系人'},
                ]
              : [],
        );
      case 'getGroupMembersInfo':
        final id = (args['userIDList'] as List).single;
        return jsonEncode([
          {
            'groupID': 'group',
            'userID': wrongTarget && id == 'peer' ? 'other' : id,
            'roleLevel': id == 'peer' ? 20 : 100,
          },
        ]);
      case 'getGroupsInfo':
        return jsonEncode([
          {'groupID': 'group', 'status': 0},
        ]);
      case 'deleteFriend':
      case 'addBlacklist':
      case 'removeBlacklist':
      case 'addFriend':
        return null;
      default:
        return jsonEncode([]);
    }
  }

  void switchAccount({String to = 'user-b'}) {
    api.vault.generation++;
    api.vault.session = session(user: to, token: 'fixture-$to-token');
    im.userId = to;
  }
}

Future<Object?> _outcome(Future<void> action) async {
  try {
    await action;
    return null;
  } catch (error) {
    return error;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final state in [GroupAccessState.left, GroupAccessState.dismissed]) {
    test(
      'actual forward blocks a $state destination before creating a message',
      () async {
        final f = _Fixture();
        f.im.recordGroupAccess('group', state);
        final error = await _outcome(
          MessageActions(f.app).forward(f.source, f.group),
        );
        expect(f.writes, isEmpty);
        expect(f.calls, isNot(contains('createForwardMessage')));
        expect(error, isNotNull);
      },
    );
  }

  test(
    'actual forward resolves unknown destination membership before sending',
    () async {
      final f = _Fixture()..joined = false;
      final error = await _outcome(
        MessageActions(f.app).forward(f.source, f.group),
      );
      expect(f.writes, isEmpty);
      expect(f.im.groupAccess('group'), GroupAccessState.left);
      expect(error, isNotNull);
    },
  );

  for (final change in ['leave', 'account']) {
    test(
      'actual forward rechecks $change after native create awaits',
      () async {
        final f = _Fixture();
        f.im.recordGroupAccess('group', GroupAccessState.member);
        final entered = Completer<void>(), resume = Completer<void>();
        f.before = (method, _) async {
          if (method == 'createForwardMessage') {
            entered.complete();
            await resume.future;
          }
        };
        final result = _outcome(
          MessageActions(f.app).forward(f.source, f.group),
        );
        await entered.future;
        if (change == 'leave') {
          f.im.recordGroupAccess('group', GroupAccessState.left);
        } else {
          f.switchAccount();
        }
        resume.complete();
        final error = await result;
        expect(f.writes, isEmpty);
        expect(error, isNotNull);
      },
    );
  }

  test(
    'retained history may still be forwarded OUT to a permitted group',
    () async {
      final f = _Fixture();
      f.im.recordGroupAccess('old-source-group', GroupAccessState.left);
      await MessageActions(f.app).forward(f.source, f.group);
      expect(f.writes, ['sendMessage:user-a']);
    },
  );

  test('a rejected native forward is never automatically sent twice', () async {
    final f = _Fixture()..sendError = '1002';
    f.im.recordGroupAccess('group', GroupAccessState.member);
    final error = await _outcome(
      MessageActions(f.app).forward(f.source, f.group),
    );
    expect(error, isNotNull);
    expect(f.writes, ['sendMessage:user-a']);
  });

  for (final action in ['delete', 'block', 'unblock']) {
    test(
      '$action cannot continue after account changes during relation lookup',
      () async {
        final f = _Fixture()..blocked = action == 'unblock';
        final entered = Completer<void>(), resume = Completer<void>();
        f.before = (method, _) async {
          if (method == 'checkFriend') {
            entered.complete();
            await resume.future;
          }
        };
        final result = _outcome(
          SocialService(f.app).changeRelationship('peer', action),
        );
        await entered.future;
        f.switchAccount();
        resume.complete();
        final error = await result;
        expect(f.writes, isEmpty);
        expect(error, isNotNull);
      },
    );
  }

  test(
    'same account logout-login invalidates earlier social action scope',
    () async {
      final f = _Fixture();
      final service = SocialService(f.app);
      f.switchAccount(to: 'user-a');
      final error = await _outcome(
        service.changeRelationship('peer', 'delete'),
      );
      expect(f.writes, isEmpty);
      expect(f.api.adapter.requests, isEmpty);
      expect(error, isNotNull);
    },
  );

  test(
    'group target lookup cannot authorize a write for a replacement account',
    () async {
      final f = _Fixture();
      final entered = Completer<void>(), resume = Completer<void>();
      f.before = (method, args) async {
        if (method == 'getGroupMembersInfo' &&
            (args['userIDList'] as List).single == 'peer') {
          entered.complete();
          await resume.future;
        }
      };
      final result = _outcome(
        SocialService(f.app)
            .groupAction('group', 'remove_member', {'user_id': 'peer'}),
      );
      await entered.future;
      f.switchAccount();
      resume.complete();
      final error = await result;
      expect(f.api.adapter.requests, isEmpty);
      expect(error, isNotNull);
    },
  );

  test(
    'group moderation requires the returned target identity to match',
    () async {
      final f = _Fixture()..wrongTarget = true;
      final error = await _outcome(
        SocialService(f.app)
            .groupAction('group', 'remove_member', {'user_id': 'peer'}),
      );
      expect(f.api.adapter.requests, isEmpty);
      expect(error, isNotNull);
    },
  );

  test(
    'single-chat forward sets a new message identity and original sender',
    () async {
      final f = _Fixture();
      await MessageActions(f.app).forward(f.source, f.peer);
      final args = f.sentArguments.single;
      expect(args['userID'], 'peer');
      expect(args['groupID'], '');
      expect(args['message']['clientMsgID'], 'new-forward-id');
      expect(args['message']['sendID'], 'user-a');
      expect(f.source.clientMsgID, 'source-id');
      expect(f.source.sendID, 'source-sender');
    },
  );

  test(
    'forward recipient cannot be redirected during native preparation',
    () async {
      final f = _Fixture();
      final target = f.peer;
      f.before = (method, _) async {
        if (method == 'createForwardMessage') target.userID = 'other';
      };
      await MessageActions(f.app).forward(f.source, target);
      expect(f.sentArguments.single['userID'], 'peer');
    },
  );

  for (final invalid in <Map<String, dynamic>>[
    {'status': 1},
    {'clientMsgID': 'other'},
    {'sendID': 'other'},
    {'groupID': 'other'},
  ]) {
    test(
      'forward rejects mismatched ACK $invalid without duplicate retry',
      () async {
        final f = _Fixture()..ack = invalid;
        final actions = MessageActions(f.app);
        expect(await _outcome(actions.forward(f.source, f.group)), isNotNull);
        expect(await _outcome(actions.forward(f.source, f.group)), isNotNull);
        expect(f.writes, ['sendMessage:user-a']);
        expect(
          f.calls.where((method) => method == 'createForwardMessage'),
          hasLength(1),
        );
      },
    );
  }

  test('uncertain native forward failure is fenced against explicit duplicate submission', () async {
    final f = _Fixture()..sendError = 'network';
    final actions = MessageActions(f.app);
    expect(await _outcome(actions.forward(f.source, f.peer)), isNotNull);
    f.sendError = null;
    expect(await _outcome(actions.forward(f.source, f.peer)), isNotNull);
    expect(f.writes, ['sendMessage:user-a']);
  });

  test(
    'concurrent forward taps have one native message and one send',
    () async {
      final f = _Fixture();
      final entered = Completer<void>(), resume = Completer<void>();
      f.before = (method, _) async {
        if (method == 'createForwardMessage') {
          entered.complete();
          await resume.future;
        }
      };
      final actions = MessageActions(f.app);
      final first = _outcome(actions.forward(f.source, f.peer));
      await entered.future;
      expect(await _outcome(actions.forward(f.source, f.peer)), isNotNull);
      resume.complete();
      expect(await first, isNull);
      expect(
        f.calls.where((method) => method == 'createForwardMessage'),
        hasLength(1),
      );
      expect(f.writes, ['sendMessage:user-a']);
    },
  );

  test(
    'membership lookup cannot authorize forward after account replacement',
    () async {
      final f = _Fixture();
      f.beforeHttp = (path) async {
        if (path.endsWith('/group/get_full_join_group_ids')) f.switchAccount();
      };
      expect(
        await _outcome(MessageActions(f.app).forward(f.source, f.group)),
        isNotNull,
      );
      expect(f.writes, isEmpty);
      expect(f.calls, isNot(contains('createForwardMessage')));
    },
  );

  test(
    'connection loss during forward preparation stops native send',
    () async {
      final f = _Fixture();
      f.before = (method, _) async {
        if (method == 'createForwardMessage') f.im.ready = false;
      };
      expect(
        await _outcome(MessageActions(f.app).forward(f.source, f.peer)),
        isNotNull,
      );
      expect(f.writes, isEmpty);
    },
  );

  test('a confirmed forward ACK remains valid if the user left while send was in flight', () async {
    final f = _Fixture();
    f.before = (method, _) async {
      if (method == 'sendMessage') {
        f.im.recordGroupAccess('group', GroupAccessState.left);
      }
    };
    await MessageActions(f.app).forward(f.source, f.group);
    expect(f.writes, ['sendMessage:user-a']);
  });

  for (final boundary in ['profile', 'blacklist', 'applicant']) {
    test('friend request checks account after $boundary await', () async {
      final f = _Fixture()..friendResult = 0;
      f.beforeHttp = (path) async {
        if (boundary == 'profile' && path.endsWith('/front/api/user/info')) {
          f.switchAccount();
        }
      };
      f.before = (method, _) async {
        if ((boundary == 'blacklist' && method == 'getBlacklist') ||
            (boundary == 'applicant' &&
                method == 'getFriendApplicationListAsApplicant')) {
          f.switchAccount();
        }
      };
      expect(
        await _outcome(SocialService(f.app).changeRelationship('peer', 'add')),
        isNotNull,
      );
      expect(f.writes, isEmpty);
    });
  }

  test(
    'relation response for a different user cannot authorize deletion',
    () async {
      final f = _Fixture()..wrongFriend = true;
      expect(
        await _outcome(
          SocialService(f.app).changeRelationship('peer', 'delete'),
        ),
        isNotNull,
      );
      expect(f.writes, isEmpty);
    },
  );

  test('group profile privacy still rejects before any native profile or relationship query', () async {
    final f = _Fixture()..profileVisible = false;
    expect(
      await _outcome(
        SocialService(f.app)
            .changeRelationship('peer', 'block', groupId: 'group'),
      ),
      isNotNull,
    );
    expect(f.calls, isEmpty);
    expect(f.writes, isEmpty);
  });

  for (final action in ['delete', 'block', 'unblock', 'add']) {
    test('authorized $action still uses the existing native contract once', () async {
      final f = _Fixture()
        ..blocked = action == 'unblock'
        ..friendResult = action == 'add' ? 0 : 1;
      await SocialService(f.app).changeRelationship('peer', action);
      expect(f.writes, [
        '${{'delete': 'deleteFriend', 'block': 'addBlacklist', 'unblock': 'removeBlacklist', 'add': 'addFriend'}[action]}:user-a',
      ]);
    });
  }

  test(
    'late contact mutation ACK does not emit into the replacement account',
    () async {
      final f = _Fixture();
      var events = 0;
      final subscription = f.im.socialChanges.stream.listen((_) => events++);
      addTearDown(subscription.cancel);
      f.before = (method, _) async {
        if (method == 'deleteFriend') f.switchAccount();
      };
      expect(
        await _outcome(
          SocialService(f.app).changeRelationship('peer', 'delete'),
        ),
        isNotNull,
      );
      await Future<void>.delayed(Duration.zero);
      expect(f.writes, ['deleteFriend:user-a']);
      expect(events, 0);
    },
  );

  for (final page in ['delete', 'unblock', 'forward']) {
    testWidgets('$page confirmation belongs to the account that opened it', (
      tester,
    ) async {
      final f = _Fixture()..blocked = page == 'unblock';
      f.im.conversations = [f.peer];
      final Widget content = page == 'delete'
          ? UserDetailPage(app: f.app, userId: 'peer')
          : page == 'unblock'
          ? BlacklistPage(app: f.app)
          : ForwardMessagePage(app: f.app, message: f.source);
      await tester.pumpWidget(MaterialApp(home: content));
      await tester.pumpAndSettle();
      final label = page == 'delete'
          ? '删除好友'
          : page == 'unblock'
          ? '移出'
          : '测试联系人';
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      f.switchAccount();
      await tester.tap(find.widgetWithText(FilledButton, '确认'));
      await tester.pumpAndSettle();
      expect(f.writes, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
