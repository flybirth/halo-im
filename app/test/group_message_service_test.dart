import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/group_message_service.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final group = ConversationInfo(
    conversationID: 'sg_group',
    groupID: 'group',
    conversationType: 3,
  );
  Message message({String sender = 'user-a'}) => Message.fromJson({
    'clientMsgID': 'message-id',
    'serverMsgID': 'server-id',
    'groupID': 'group',
    'sessionType': 3,
    'sendID': sender,
    'seq': 42,
    'contentType': 101,
    'status': 2,
    'attachedInfoElem': {
      'groupHasReadInfo': {'hasReadCount': 0, 'unreadCount': 2},
    },
  });
  dynamic response({String id = 'message-id', int read = 1, int unread = 1}) =>
      reply({
        'errCode': 0,
        'data': {
          'clientMsgID': id,
          'serverMsgID': 'server-id',
          'hasReadCount': read,
          'unreadCount': unread,
          'readUserIDs': ['reader'],
          'unreadUserIDs': unread == 0 ? <String>[] : ['unread'],
        },
      });

  ChatController readingChat(
    AppController app,
    GroupMessageService service, {
    ConversationInfo? conversation,
  }) {
    final chat = ChatController(
      app.im,
      conversation ?? group,
      loadGroupReadCounts: (message) async {
        final status = await service.readStatus(message, conversation ?? group);
        return GroupHasReadInfo.fromJson(status.counts);
      },
    );
    addTearDown(chat.dispose);
    return chat;
  }

  Future<(ApiFixture, AppController, GroupMessageService)> setup(
    Handler handler,
  ) async {
    final fixture = ApiFixture(handler);
    await fixture.vault.save(session());
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'user-a';
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
      app.dispose();
    });
    return (fixture, app, GroupMessageService(app));
  }

  test(
    'group read status uses existing IM token endpoint and response envelope',
    () async {
      final (fixture, _, service) = await setup((_) => response());
      final value = await service.readStatus(message(), group);
      final request = fixture.adapter.requests.single;
      expect(request.path, endsWith('/msg/get_group_message_read_status'));
      expect(request.data, {
        'conversationID': 'sg_group',
        'groupID': 'group',
        'seq': 42,
      });
      expect(request.headers['token'], 'im-token');
      expect(request.headers['Authorization'], isNull);
      expect(request.headers['operationID'], startsWith('linkx_'));
      expect(request.followRedirects, false);
      expect(value.readCount, 1);
      expect(value.readIds, ['reader']);
      expect(value.unreadIds, ['unread']);
    },
  );

  test(
    'foreign sender, wrong group and unsent messages never request receipts',
    () async {
      final (fixture, _, service) = await setup((_) => response());
      await expectLater(
        service.readStatus(message(sender: 'peer'), group),
        throwsA(isA<ApiError>()),
      );
      await expectLater(
        service.readStatus(message()..groupID = 'elsewhere', group),
        throwsA(isA<ApiError>()),
      );
      await expectLater(
        service.readStatus(message()..seq = 0, group),
        throwsA(isA<ApiError>()),
      );
      expect(fixture.adapter.requests, isEmpty);
    },
  );

  test(
    'read response cannot update a different message or survive account change',
    () async {
      final (_, _, service) = await setup((_) => response(id: 'wrong-id'));
      await expectLater(
        service.readStatus(message(), group),
        throwsA(isA<ApiError>()),
      );
      final done = Completer<void>();
      final (lateFixture, lateApp, lateService) = await setup((_) async {
        await done.future;
        return response();
      });
      final request = lateService.readStatus(message(), group);
      final assertion = expectLater(request, throwsA(isA<ApiError>()));
      await Future<void>.delayed(Duration.zero);
      await lateFixture.vault.clear();
      lateApp.im.userId = 'new-user';
      done.complete();
      await assertion;
    },
  );

  test('group display uses counts instead of single-chat read boolean', () {
    final value = message()..isRead = true;
    expect(messageDeliveryStatus(value, group: true), '已读 0 · 未读 2');
    expect(messageDeliveryStatus(value, group: false), '已读');
    expect(hasGroupReadStats(value, group, 'user-a'), true);
    expect(hasGroupReadStats(value, group, 'someone-else'), false);
    value.status = 1;
    expect(messageDeliveryStatus(value, group: true), '发送中');
    value.status = 3;
    expect(messageDeliveryStatus(value, group: true), '发送失败');
  });

  test(
    'admin revoke rechecks fresh actor/target hierarchy and fails closed',
    () async {
      final (_, app, service) = await setup((_) => ok());
      var actorRole = 60, targetRole = 20;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(app.im.sdk.channel, (call) async {
            if (call.method != 'getGroupMembersInfo') return null;
            final id = ((call.arguments as Map)['userIDList'] as List).single;
            return jsonEncode([
              {
                'groupID': 'group',
                'userID': id,
                'roleLevel': id == 'user-a' ? actorRole : targetRole,
              },
            ]);
          });
      expect(
        await service.canAdminRevoke(message(sender: 'peer'), group),
        true,
      );
      actorRole = 20;
      await expectLater(
        service.authorizeRevoke(message(sender: 'peer'), group),
        throwsA(isA<ApiError>()),
      );
      actorRole = 60;
      targetRole = 60;
      expect(
        await service.canAdminRevoke(message(sender: 'peer'), group),
        false,
      );
      targetRole = 100;
      expect(
        await service.canAdminRevoke(message(sender: 'peer'), group),
        false,
      );
      actorRole = 100;
      targetRole = 60;
      expect(
        await service.canAdminRevoke(message(sender: 'peer'), group),
        true,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            app.im.sdk.channel,
            (call) async => throw PlatformException(code: 'offline'),
          );
      expect(
        await service.canAdminRevoke(message(sender: 'peer'), group),
        false,
      );
    },
  );

  test(
    'chat without moderation authorization never revokes other people messages',
    () async {
      final (_, app, _) = await setup((_) => ok());
      final chat = ChatController(app.im, group);
      addTearDown(chat.dispose);
      var nativeCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(app.im.sdk.channel, (call) async {
            nativeCalls++;
            return null;
          });
      await expectLater(
        chat.revoke(message(sender: 'peer')),
        throwsA(isA<ApiError>()),
      );
      expect(nativeCalls, 0);
    },
  );

  test('read updates only matching message and retains history', () async {
    final (_, app, _) = await setup((_) => ok());
    final chat = ChatController(app.im, group);
    addTearDown(chat.dispose);
    chat.items = [message(), message()..clientMsgID = 'different'];
    chat.updateGroupReadStatus(
      'message-id',
      GroupHasReadInfo.fromJson({'hasReadCount': 1, 'unreadCount': 1}),
    );
    expect(chat.items.length, 2);
    expect(
      chat.items.first.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
      1,
    );
    expect(chat.items.last.attachedInfoElem!.groupHasReadInfo!.hasReadCount, 0);
  });

  Message counted(int seq, {int unread = 2, String sender = 'user-a'}) =>
      Message.fromJson({
        'clientMsgID': 'm$seq',
        'groupID': 'group',
        'sendID': sender,
        'seq': seq,
        'sendTime': seq,
        'contentType': 101,
        'status': 2,
        'attachedInfoElem': {
          'groupHasReadInfo': {'hasReadCount': 0, 'unreadCount': unread},
        },
      });

  test(
    'visible group chat applies server read counts and then stops',
    () async {
      final (fixture, app, service) = await setup(
        (options) =>
            response(id: 'm${(options.data as Map)['seq']}', unread: 0),
      );
      final chat = readingChat(app, service);
      final peer = counted(40, sender: 'peer');
      final sending = counted(41)..status = 1;
      final zeroSnapshot = counted(39, unread: 0);
      final unsent = counted(38)..seq = 0;
      chat.items = [counted(42), peer, sending, zeroSnapshot, unsent];
      await chat.refreshVisibleGroupReads();
      expect(
        fixture.adapter.requests
            .map((request) => (request.data as Map)['seq'])
            .toSet(),
        {42, 39},
      );
      expect(
        chat.items.first.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
        1,
      );
      expect(
        chat.items.first.attachedInfoElem!.groupHasReadInfo!.unreadCount,
        0,
      );
      expect(zeroSnapshot.attachedInfoElem!.groupHasReadInfo!.hasReadCount, 1);
      fixture.adapter.requests.clear();
      await chat.refreshVisibleGroupReads();
      expect(fixture.adapter.requests, isEmpty);
    },
  );

  test('read refresh only asks for the newest unread messages', () async {
    final (fixture, app, service) = await setup(
      (options) => response(id: 'm${(options.data as Map)['seq']}'),
    );
    final chat = readingChat(app, service);
    chat.items = [for (var seq = 1; seq <= 9; seq++) counted(seq)];
    await chat.refreshVisibleGroupReads();
    expect(fixture.adapter.requests, hasLength(8));
    final seqs = fixture.adapter.requests
        .map((request) => (request.data as Map)['seq'])
        .toSet();
    expect(seqs, {2, 3, 4, 5, 6, 7, 8, 9});
    expect(chat.items.last.attachedInfoElem!.groupHasReadInfo!.hasReadCount, 1);
    expect(
      chat.items.first.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
      0,
    );
  });

  test('hiding the chat drops an in-flight group read count', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final (_, app, service) = await setup((_) async {
      if (!started.isCompleted) started.complete();
      await release.future;
      return response();
    });
    final chat = readingChat(app, service);
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    chat.items = [message()];
    final pending = chat.refreshVisibleGroupReads();
    await started.future.timeout(const Duration(seconds: 2));
    chat.visible = false;
    release.complete();
    await pending;
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
      0,
    );
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.unreadCount,
      2,
    );
  });

  test('a failed read refresh keeps the send-time snapshot', () async {
    final (_, app, service) = await setup((_) => reply({'errCode': 500}));
    final chat = readingChat(app, service);
    chat.items = [message()];
    await chat.refreshVisibleGroupReads();
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
      0,
    );
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.unreadCount,
      2,
    );
  });

  test('single chat never requests group read counts', () async {
    final (fixture, app, service) = await setup((_) => response());
    final chat = readingChat(
      app,
      service,
      conversation: ConversationInfo(
        conversationID: 'si_peer',
        userID: 'peer',
        conversationType: 1,
      ),
    );
    chat.items = [message()];
    await chat.refreshVisibleGroupReads();
    expect(fixture.adapter.requests, isEmpty);
  });

  test('opening a group chat refreshes unread messages from history', () async {
    final (fixture, app, service) = await setup(
      (options) => response(id: 'm${(options.data as Map)['seq']}', unread: 0),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(app.im.sdk.channel, (call) async {
          if (call.method == 'getAdvancedHistoryMessageList') {
            return jsonEncode({
              'errCode': 0,
              'isEnd': true,
              'messageList': [
                {
                  'clientMsgID': 'm42',
                  'groupID': 'group',
                  'sendID': 'user-a',
                  'seq': 42,
                  'sendTime': 42,
                  'contentType': 101,
                  'status': 2,
                  'attachedInfoElem': {
                    'groupHasReadInfo': {'hasReadCount': 0, 'unreadCount': 2},
                  },
                },
              ],
            });
          }
          return null;
        });
    final chat = readingChat(app, service);
    await chat.load();
    await chat.refreshVisibleGroupReads();
    expect(fixture.adapter.requests, hasLength(1));
    expect((fixture.adapter.requests.single.data as Map)['seq'], 42);
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
      1,
    );
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.unreadCount,
      0,
    );
    fixture.adapter.requests.clear();
    await chat.load();
    await chat.refreshVisibleGroupReads();
    expect(fixture.adapter.requests, hasLength(1));
    expect(
      chat.items.single.attachedInfoElem!.groupHasReadInfo!.hasReadCount,
      1,
    );
  });
}
