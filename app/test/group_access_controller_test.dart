import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'support/fakes.dart';

class _Fixture {
  _Fixture({Object? joined = 'true', int status = 0}) {
    joinedResult = joined;
    groupStatus = status;
    api = ApiFixture((options) async {
      membershipRequests++;
      if (onPayload != null) {
        return reply({
          'errCode': 0,
          'data': await onPayload!(
            Map<String, dynamic>.from(options.data as Map),
          ),
        });
      }
      final value = onCheck == null ? joinedResult : await onCheck!();
      final valid =
          value == true ||
          value == false ||
          value == 'true' ||
          value == 'false';
      return reply({
        'errCode': 0,
        'data': {
          'equal': false,
          if (valid)
            'groupIDs': value == true || value == 'true' ? ['group'] : [],
        },
      });
    });
    im = OpenImService(api.origins, 2, imToken: () => token)
      ..ready = true
      ..userId = 'self';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, handle);
    chat = ChatController(
      im,
      ConversationInfo(
        conversationID: 'sg_group',
        conversationType: 3,
        groupID: 'group',
      ),
    );
  }
  late OpenImService im;
  late ApiFixture api;
  late ChatController chat;
  Object? joinedResult;
  int groupStatus = 0, creates = 0, sends = 0, historyReads = 0;
  int membershipRequests = 0;
  String token = 'test-im-token';
  FutureOr<Map<String, dynamic>> Function(Map<String, dynamic>)? onPayload;
  FutureOr<Object?> Function()? onCheck, onCreate;
  FutureOr<Object?> Function(Map<String, dynamic>)? onSend;
  File? file;
  Map<String, dynamic> message() => {
    'clientMsgID': 'message-id',
    'sendID': 'self',
    'groupID': 'group',
    'sessionType': 3,
    'contentType': file == null ? 101 : 105,
    'status': 1,
    if (file != null)
      'fileElem': {
        'filePath': file!.path,
        'fileName': 'fixture.txt',
        'fileSize': file!.lengthSync(),
      },
  };
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'isJoinGroup') {
      return onCheck == null ? joinedResult : await onCheck!();
    }
    if (call.method == 'getGroupsInfo') {
      return jsonEncode([
        {'groupID': 'group', 'status': groupStatus},
      ]);
    }
    if (call.method.startsWith('create')) {
      creates++;
      return onCreate == null ? jsonEncode(message()) : await onCreate!();
    }
    if (call.method == 'sendMessage') {
      sends++;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      return onSend == null
          ? jsonEncode({...args['message'] as Map, 'status': 2})
          : await onSend!(args);
    }
    if (call.method == 'getAdvancedHistoryMessageList') {
      historyReads++;
      return jsonEncode({
        'isEnd': true,
        'messageList': [message()],
      });
    }
    return null;
  }

  Future<void> ready() => chat.refreshGroupAccess();
  void state(GroupAccessState value) => im.recordGroupAccess('group', value);
  Future<void> close() async {
    chat.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    await im.groupAccessChanges.close();
    await im.socialChanges.close();
    await im.messages.close();
    await im.uploadProgress.close();
    await im.invalidations.close();
    im.dispose();
  }
}

Matcher get _leftError => isA<ApiError>().having(
  (error) => error.message,
  'message',
  '无法在已退出群聊中发送消息',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Fixture f;
  tearDown(() async => f.close());

  test('entry validates membership before enabling send; a left group loads no history', () async {
    f = _Fixture(joined: 'false');
    expect(f.chat.canSend, false);
    expect(f.chat.sendBlockedReason, '正在确认群聊状态…');
    await f.ready();
    expect(f.chat.sendBlockedReason, '无法在已退出群聊中发送消息');
    await f.chat.load();
    expect(f.historyReads, 0);
    expect(f.chat.items, isEmpty);
    expect(f.chat.canSend, false);
  });

  for (final result in [null, '', 'not a bool']) {
    test(
      'malformed membership result $result is unknown, not a confirmed leave',
      () async {
        f = _Fixture(joined: result);
        await f.ready();
        expect(f.im.groupAccess('group'), GroupAccessState.unknown);
        expect(f.chat.sendBlockedReason, '暂时无法确认群成员状态，请稍后重试');
        await expectLater(f.chat.sendText('blocked'), throwsA(isA<ApiError>()));
        expect(f.creates, 0);
        expect(f.sends, 0);
      },
    );
  }

  test(
    'query failure does not replace a confirmed member or departure',
    () async {
      f = _Fixture();
      await f.ready();
      f.onCheck = () => throw PlatformException(code: 'network');
      await f.chat.refreshGroupAccess(force: true);
      expect(f.chat.canSend, true);
      f.state(GroupAccessState.left);
      await f.chat.refreshGroupAccess(force: true);
      expect(f.chat.sendBlockedReason, '无法在已退出群聊中发送消息');
    },
  );

  test(
    'dismissed group is read only even if local membership remains true',
    () async {
      f = _Fixture(status: 2);
      await f.ready();
      expect(f.chat.canSend, false);
      expect(f.chat.sendBlockedReason, '群聊已解散，无法发送消息');
    },
  );

  test('authoritative query repairs a missed rejoin callback', () async {
    f = _Fixture(joined: 'false');
    await f.ready();
    expect(f.chat.canSend, false);
    f.joinedResult = 'true';
    await f.chat.refreshGroupAccess(force: true);
    expect(f.chat.canSend, true);
  });

  test(
    'short membership cache is not reused after origin or token changes',
    () async {
      f = _Fixture();
      await f.ready();
      expect(f.membershipRequests, 1);
      f.api.origins.current = Uri.parse('https://second.example.test');
      await f.chat.refreshGroupAccess();
      expect(f.membershipRequests, 2);
      expect(f.api.adapter.requests.last.uri.host, 'second.example.test');
      f.token = 'new-test-im-token';
      await f.chat.refreshGroupAccess();
      expect(f.membershipRequests, 3);
      expect(f.api.adapter.requests.last.headers['token'], 'new-test-im-token');
    },
  );

  test(
    'membership response from a previous origin cannot change current state',
    () async {
      f = _Fixture();
      await f.ready();
      final response = Completer<Object?>();
      f.onCheck = () => response.future;
      final pending = f.chat.refreshGroupAccess(force: true);
      await Future<void>.delayed(Duration.zero);
      f.api.origins.current = Uri.parse('https://second.example.test');
      response.complete('false');
      await pending;
      expect(f.im.groupAccess('group'), GroupAccessState.member);
    },
  );

  test('permission denial remains Chinese even if authoritative reconciliation fails', () async {
    f = _Fixture();
    await f.ready();
    f.onCheck = () => throw const SocketException('offline');
    f.onSend = (_) =>
        throw PlatformException(code: '1002', message: 'NoPermissionError');
    await expectLater(
      f.chat.sendText('restricted'),
      throwsA(
        isA<ApiError>().having(
          (error) => error.message,
          'message',
          '当前没有在该群发送消息的权限，请检查群聊状态',
        ),
      ),
    );
    expect(f.im.groupAccess('group'), GroupAccessState.member);
    expect(f.chat.error, '当前没有在该群发送消息的权限，请检查群聊状态');
  });

  test('shared short cache avoids repeated full group requests while force bypasses it', () async {
    f = _Fixture();
    await f.ready();
    expect(f.membershipRequests, 1);
    await Future.wait([
      f.chat.refreshGroupAccess(),
      f.chat.refreshGroupAccess(),
    ]);
    expect(f.membershipRequests, 1);
    await f.chat.refreshGroupAccess(force: true);
    expect(f.membershipRequests, 2);
    f.state(GroupAccessState.left);
    f.joinedResult = 'false';
    await f.chat.refreshGroupAccess();
    expect(f.membershipRequests, 3);
  });

  test('equal hash response retries with a different hash and accepts explicit null as empty', () async {
    f = _Fixture();
    await f.ready();
    final hashes = <Object?>[];
    f.onPayload = (request) {
      expect(request['userID'], 'self');
      hashes.add(request['idHash']);
      return request['idHash'] == 0
          ? {'equal': true}
          : {'equal': false, 'groupIDs': null};
    };
    await f.chat.refreshGroupAccess(force: true);
    expect(hashes, [0, 1]);
    expect(f.chat.sendBlockedReason, '无法在已退出群聊中发送消息');
    final requests = f.api.adapter.requests;
    expect(requests.last.headers['token'], 'test-im-token');
    expect(requests.last.followRedirects, false);
    expect(requests.last.path, endsWith('/group/get_full_join_group_ids'));
  });

  for (final payload in [
    {'equal': true},
    {'equal': false},
    {
      'equal': false,
      'groupIDs': ['group', 7],
    },
    {'groupIDs': <String>[]},
  ]) {
    test(
      'incomplete authoritative payload does not fabricate a leave: $payload',
      () async {
        f = _Fixture();
        await f.ready();
        f.onPayload = (_) => payload;
        await f.chat.refreshGroupAccess(force: true);
        expect(f.im.groupAccess('group'), GroupAccessState.member);
        expect(f.chat.canSend, true);
      },
    );
  }

  test(
    'another member leaving does not disable current user; self removal does',
    () async {
      f = _Fixture();
      await f.ready();
      final listener = f.im.createGroupListener();
      listener.groupMemberDeleted(
        GroupMembersInfo(groupID: 'group', userID: 'other'),
      );
      expect(f.chat.canSend, true);
      listener.groupMemberDeleted(
        GroupMembersInfo(groupID: 'group', userID: 'self'),
      );
      expect(f.chat.canSend, false);
      listener.groupMemberAdded(
        GroupMembersInfo(groupID: 'group', userID: 'self'),
      );
      expect(f.chat.canSend, true);
    },
  );

  test('joined/deleted/dismissed events update state and rejoin clears read only', () async {
    f = _Fixture();
    await f.ready();
    final listener = f.im.createGroupListener();
    listener.joinedGroupDeleted(GroupInfo(groupID: 'group'));
    expect(f.chat.canSend, false);
    // A subsequent authoritative query can also recover a missed rejoin event.
    f.joinedResult = 'false';
    await f.chat.refreshGroupAccess(force: true);
    expect(f.chat.canSend, false);
    listener.joinedGroupAdded(GroupInfo(groupID: 'group'));
    expect(f.chat.canSend, true);
    listener.groupDismissed(GroupInfo(groupID: 'group'));
    expect(f.chat.sendBlockedReason, '群聊已解散，无法发送消息');
  });

  test(
    'old positive query completing after leave cannot reopen the composer',
    () async {
      f = _Fixture();
      await f.ready();
      final pending = Completer<Object?>();
      f.onCheck = () => pending.future;
      final refresh = f.chat.refreshGroupAccess(force: true);
      f.state(GroupAccessState.left);
      pending.complete('true');
      await refresh;
      expect(f.chat.canSend, false);
    },
  );

  test(
    'old negative query completing after rejoin cannot disable the composer',
    () async {
      f = _Fixture();
      await f.ready();
      final pending = Completer<Object?>();
      f.onCheck = () => pending.future;
      final refresh = f.chat.refreshGroupAccess(force: true);
      f.state(GroupAccessState.member);
      pending.complete('false');
      await refresh;
      expect(f.chat.canSend, true);
    },
  );

  test(
    'late membership query and listener cannot change a new login generation',
    () async {
      f = _Fixture();
      await f.ready();
      final listener = f.im.createGroupListener();
      final pending = Completer<Object?>();
      f.onCheck = () => pending.future;
      final refresh = f.chat.refreshGroupAccess(force: true);
      await f.im.disconnect();
      f.im
        ..userId = 'self'
        ..ready = true;
      listener.joinedGroupDeleted(GroupInfo(groupID: 'group'));
      pending.complete('false');
      await refresh;
      expect(f.im.groupAccess('group'), GroupAccessState.unknown);
      expect(f.chat.canSend, false);
    },
  );

  test(
    'successful local quit updates read-only state even without SDK event',
    () async {
      f = _Fixture();
      await f.ready();
      await f.im.quitGroup('group');
      expect(f.chat.canSend, false);
      expect(f.chat.sendBlockedReason, '无法在已退出群聊中发送消息');
    },
  );

  final sendKinds = <String, Future<void> Function(ChatController)>{
    'text': (chat) => chat.sendText('text'),
    'mention': (chat) => chat.sendText('@member', mentions: {'other': '成员'}),
    'sticker': (chat) => chat.sendSticker({'name': '笑脸'}),
    'image': (chat) => chat.sendImage('image.png'),
    'voice': (chat) => chat.sendVoice('voice.m4a', 2),
    'video': (chat) => chat.sendVideo('video.mp4', 'cover.png', 2),
    'file': (chat) => chat.sendFile('file.txt', 'file.txt'),
    'forward': (chat) =>
        chat.send(Message(clientMsgID: 'forward', contentType: 101)),
    'retry': (chat) =>
        chat.retryFailed(Message(clientMsgID: 'failed', contentType: 105)),
  };
  for (final entry in sendKinds.entries) {
    test(
      '${entry.key} is rejected before creating or queuing after leave',
      () async {
        f = _Fixture();
        await f.ready();
        f.state(GroupAccessState.left);
        await expectLater(entry.value(f.chat), throwsA(_leftError));
        expect(f.creates, 0);
        expect(f.sends, 0);
        expect(f.chat.items, isEmpty);
        expect(f.chat.sending, false);
      },
    );
  }

  test(
    'leave during asynchronous message preparation prevents sending or queuing',
    () async {
      f = _Fixture();
      await f.ready();
      final pending = Completer<Object?>();
      f.onCreate = () => pending.future;
      var queued = false;
      final send = f.chat.sendText('draft', onQueued: () => queued = true);
      await Future<void>.delayed(Duration.zero);
      f.state(GroupAccessState.left);
      pending.complete(jsonEncode(f.message()));
      await expectLater(send, throwsA(_leftError));
      expect(queued, false);
      expect(f.sends, 0);
      expect(f.chat.items, isEmpty);
    },
  );

  test(
    'generic permission code does not incorrectly mark a group as left',
    () async {
      f = _Fixture();
      await f.ready();
      f.onSend = (_) =>
          throw PlatformException(code: '1002', message: 'NoPermissionError');
      await expectLater(
        f.chat.sendText('restricted'),
        throwsA(
          isA<ApiError>().having(
            (error) => error.message,
            'message',
            '当前没有在该群发送消息的权限，请检查群聊状态',
          ),
        ),
      );
      expect(f.chat.canSend, true);
      expect(f.chat.sendBlockedReason, null);
      expect(f.im.groupAccess('group'), GroupAccessState.member);
    },
  );

  test('permission denial plus explicit nonmember query produces friendly leave reason', () async {
    f = _Fixture();
    await f.ready();
    f.onSend = (_) {
      f.joinedResult = 'false';
      throw PlatformException(code: '1002', message: 'NoPermissionError');
    };
    await expectLater(f.chat.sendText('restricted'), throwsA(_leftError));
    expect(f.chat.canSend, false);
    expect(f.sends, 1);
  });

  test(
    'native send ACK remains authoritative when leave happens during send',
    () async {
      f = _Fixture();
      await f.ready();
      f.onSend = (arguments) {
        f.state(GroupAccessState.left);
        return jsonEncode({...arguments['message'] as Map, 'status': 2});
      };
      await f.chat.sendText('sent before leave');
      expect(f.chat.items.single.status, 2);
      expect(f.chat.failed, isEmpty);
      expect(f.chat.canSend, false);
    },
  );

  test(
    'automatic file upload recovery is prevented when membership changes',
    () async {
      f = _Fixture();
      await f.ready();
      final directory = await Directory.systemTemp.createTemp(
        'linkx-group-upload-',
      );
      final file = File('${directory.path}/fixture.txt')
        ..writeAsStringSync('group upload test');
      f.file = file;
      f.onSend = (_) {
        f.state(GroupAccessState.left);
        throw PlatformException(
          code: '10005',
          message:
              'Post "https://im.example.test/object/auth_sign": unexpected EOF',
        );
      };
      try {
        await expectLater(
          f.chat.sendFile(file.path, 'fixture.txt'),
          throwsA(_leftError),
        );
        expect(f.sends, 1);
        expect(f.chat.items, hasLength(1));
        expect(f.chat.isPending(f.chat.items.single), false);
      } finally {
        // Delete only the exact two resources created by this test.
        await file.delete();
        await directory.delete();
      }
    },
  );
}
