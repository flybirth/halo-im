import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/im/social_service.dart';
import 'package:linkx_flutter/ui/group_pages.dart';
import 'package:linkx_flutter/ui/social_pages.dart';

import 'support/fakes.dart';

class _Fixture {
  _Fixture() {
    api = ApiFixture((request) async {
      if (request.path.endsWith('/group/get_full_join_group_ids')) {
        return reply({
          'errCode': 0,
          'data': {
            'equal': false,
            'groupIDs': ['group'],
          },
        });
      }
      if (request.method == 'POST') {
        writes.add((
          Uri.parse(request.path).path,
          '${request.headers['Authorization']}',
        ));
        await beforeResponse?.call(request.path);
      }
      return ok({'nickname': '联系人', 'group_profile_visible': true});
    })..vault.session = session();
    im =
        OpenImService(
            api.origins,
            2,
            imToken: () => api.vault.session?.imToken ?? '',
          )
          ..ready = true
          ..userId = 'user-a';
    app = AppController(api: api.api, vault: api.vault, im: im)
      ..authenticated = true;
    messenger.setMockMethodCallHandler(im.sdk.channel, native);
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async {
        pickerCalls++;
        await onPick?.call();
        return pickerCancelled ? null : 'assets/brand/halo-logo.png';
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(im.sdk.channel, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'),
        null,
      );
      im.dispose();
      app.dispose();
    });
  }
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late final ApiFixture api;
  late final OpenImService im;
  late final AppController app;
  final writes = <(String, String)>[];
  int role = 100, sends = 0, pickerCalls = 0;
  bool pickerCancelled = false;
  bool wrongMember = false;
  Future<void> Function(String path)? beforeResponse;
  Future<void> Function()? onPick, onCreate;
  Future<void> Function()? onRole;
  final nativeCalls = <String>[];

  void switchAccount() {
    api.vault.generation++;
    api.vault.session = session(user: 'user-b', token: 'fixture-b-token');
    im.userId = 'user-b';
  }

  void refreshToken() {
    api.vault.session = session(token: 'refreshed-token');
  }

  Future<dynamic> native(MethodCall call) async {
    nativeCalls.add(call.method);
    final args = call.arguments is Map
        ? call.arguments as Map
        : <String, dynamic>{};
    switch (call.method) {
      case 'getGroupMembersInfo':
        await onRole?.call();
        return jsonEncode([
          {
            'groupID': 'group',
            'userID': wrongMember
                ? 'other-user'
                : (args['userIDList'] as List).single,
            'roleLevel': role,
            'nickname': '原群昵称',
          },
        ]);
      case 'getGroupsInfo':
        return jsonEncode([
          {'groupID': 'group', 'groupName': '测试群', 'status': 0},
        ]);
      case 'checkFriend':
        return jsonEncode([
          {'userID': 'peer', 'result': 1},
        ]);
      case 'getBlacklist':
        return jsonEncode([]);
      case 'getFriendList':
        return jsonEncode([
          {'userID': 'peer', 'nickname': '联系人', 'remark': '原备注'},
        ]);
      case 'createTextAtMessage':
        await onCreate?.call();
        return jsonEncode({
          ...mention(1).toJson(),
          'atTextElem': {
            'text': args['text'],
            'atUserList': args['atUserIDList'],
          },
        });
      case 'sendMessage':
        sends++;
        return jsonEncode({...args['message'] as Map, 'status': 2});
      default:
        return null;
    }
  }

  Message mention(int status) => Message.fromJson({
    'clientMsgID': 'mention-id',
    'sendID': 'user-a',
    'groupID': 'group',
    'sessionType': 3,
    'contentType': 106,
    'status': status,
    'atTextElem': {
      'text': '@所有人 测试',
      'atUserList': ['AtAllTag'],
    },
  });

  Future<ChatController> chat() async {
    final chat = ChatController(
      im,
      ConversationInfo(
        conversationID: 'sg_group',
        groupID: 'group',
        conversationType: 3,
      ),
    );
    addTearDown(chat.dispose);
    await chat.refreshGroupAccess();
    return chat;
  }
}

Future<Object?> _outcome(Future<void> operation) async {
  try {
    await operation;
    return null;
  } catch (error) {
    return error;
  }
}

Future<void> _mount(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(600, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: child));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final group in [true, false]) {
    testWidgets(
      '${group ? 'own group nickname' : 'friend remark'} prompt cannot write under a replacement account',
      (tester) async {
        final f = _Fixture();
        await _mount(
          tester,
          group
              ? GroupDetailPage(app: f.app, groupId: 'group')
              : UserDetailPage(app: f.app, userId: 'peer'),
        );
        final label = group ? '我在本群的昵称' : '修改备注';
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(find.byType(TextFormField)).controller?.text,
          group ? '原群昵称' : '原备注',
        );
        await tester.enterText(find.byType(TextFormField), '新名称');
        f.switchAccount();
        await tester.tap(find.widgetWithText(FilledButton, '确认'));
        await tester.pumpAndSettle();
        expect(f.writes, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'group invite loop stops before another request after account replacement',
    (tester) async {
      final f = _Fixture();
      f.beforeResponse = (path) async {
        if (path.endsWith('/group/add_member') && f.writes.length == 1) {
          f.switchAccount();
        }
      };
      await _mount(tester, GroupDetailPage(app: f.app, groupId: 'group'));
      await tester.tap(find.text('邀请好友'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(ChooseContactsPage)))
          .pop({'peer', 'second-peer'});
      await tester.pumpAndSettle();
      expect(f.writes, [
        ('/front/api/group/add_member', 'Bearer business-token'),
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final change in ['account', 'demotion']) {
    testWidgets('group avatar checks $change after system picker returns', (
      tester,
    ) async {
      final f = _Fixture();
      f.onPick = () async {
        if (change == 'account') {
          f.switchAccount();
        } else {
          f.role = 20;
        }
      };
      await _mount(tester, GroupDetailPage(app: f.app, groupId: 'group'));
      await tester.ensureVisible(find.text('更换群头像'));
      await tester.runAsync(() async {
        await tester.tap(find.text('更换群头像'));
        // Allow real MultipartFile IO in the existing implementation to finish.
        // No server or platform picker is invoked; both boundaries are mocked.
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(f.pickerCalls, 1);
      expect(f.writes, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final entry in ['compose', 'retry', 'send']) {
    test('@all $entry checks current role before any native send', () async {
      final f = _Fixture()..role = 20;
      final chat = await f.chat();
      final failed = f.mention(3);
      chat.items = [failed];
      chat.failed.add(failed.clientMsgID!);
      final error = await _outcome(switch (entry) {
        'compose' => chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'}),
        'retry' => chat.retryFailed(failed),
        _ => chat.send(failed),
      });
      expect(f.sends, 0);
      expect(error, isNotNull);
    });
  }

  test(
    '@all demotion during native preparation is checked before dispatch',
    () async {
      final f = _Fixture()..onCreate = null;
      final chat = await f.chat();
      f.onCreate = () async {
        f.role = 20;
      };
      final error = await _outcome(
        chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'}),
      );
      expect(f.sends, 0);
      expect(error, isNotNull);
    },
  );

  for (final action in ['nickname', 'remark', 'avatar', 'invite']) {
    test(
      '$action accepts a same-account token refresh without changing authority',
      () async {
        final f = _Fixture();
        final service = SocialService(f.app);
        f.refreshToken();
        await switch (action) {
          'nickname' => service.setGroupNickname('group', '新名称'),
          'remark' => service.setFriendRemark('peer', '新备注'),
          'avatar' => service.setGroupAvatar(
            'group',
            'assets/brand/halo-logo.png',
          ),
          _ => service.inviteMembers('group', ['peer']),
        };
        expect(f.writes, hasLength(1));
        expect(f.writes.single.$2, 'Bearer refreshed-token');
        final request = f.api.adapter.requests
            .where((request) => request.method == 'POST')
            .last;
        if (action == 'nickname') {
          expect(request.data, {'group_id': 'group', 'nickname': '新名称'});
        }
        if (action == 'remark') {
          expect(request.data, {'friend_user_id': 'peer', 'remark': '新备注'});
        }
        if (action == 'invite') {
          expect(request.data, {'group_id': 'group', 'user_id': 'peer'});
        }
      },
    );
  }

  test(
    'invite loop permits token refresh between independent same-account writes',
    () async {
      final f = _Fixture();
      f.beforeResponse = (_) async {
        if (f.writes.length == 1) f.refreshToken();
      };
      await SocialService(f.app)
          .inviteMembers('group', ['peer', 'second-peer']);
      expect(f.writes.map((entry) => entry.$2), [
        'Bearer business-token',
        'Bearer refreshed-token',
      ]);
    },
  );

  test('invite loop retains partial failure feedback and never replays failed writes', () async {
    final f = _Fixture();
    f.beforeResponse = (_) async {
      if (f.writes.length == 1) throw const ApiError('该成员无法加入');
    };
    final error = await _outcome(
      SocialService(f.app).inviteMembers('group', ['peer', 'second-peer']),
    );
    expect(f.writes, hasLength(2));
    expect('$error', contains('已邀请 1 人，1 人失败'));
  });

  test(
    'invite recipients are snapshotted before the first asynchronous boundary',
    () async {
      final f = _Fixture();
      final recipients = {'peer'};
      f.beforeResponse = (_) async {
        recipients.add('not-confirmed');
      };
      await SocialService(f.app).inviteMembers('group', recipients);
      expect(f.writes, hasLength(1));
    },
  );

  test(
    'group departure between invites stops before the next mutation',
    () async {
      final f = _Fixture();
      f.beforeResponse = (_) async {
        f.im.recordGroupAccess('group', GroupAccessState.left);
      };
      final error = await _outcome(
        SocialService(f.app).inviteMembers('group', ['peer', 'second-peer']),
      );
      expect(f.writes, hasLength(1));
      expect(error, isNotNull);
    },
  );

  for (final action in ['nickname', 'avatar', 'invite']) {
    test('$action rechecks account after current-member lookup', () async {
      final f = _Fixture();
      final service = SocialService(f.app);
      f.onRole = () async {
        f.switchAccount();
      };
      final error = await _outcome(switch (action) {
        'nickname' => service.setGroupNickname('group', '新名称'),
        'avatar' => service.setGroupAvatar(
          'group',
          'assets/brand/halo-logo.png',
        ),
        _ => service.inviteMembers('group', ['peer']),
      });
      expect(f.writes, isEmpty);
      expect(error, isNotNull);
    });
  }

  test(
    'same-user re-login does not continue an earlier nickname prompt',
    () async {
      final f = _Fixture();
      final service = SocialService(f.app);
      f.api.vault.generation++;
      f.refreshToken();
      expect(
        await _outcome(service.setGroupNickname('group', '新名称')),
        isNotNull,
      );
      expect(f.writes, isEmpty);
    },
  );

  for (final role in [60, 100]) {
    test(
      'role $role may send @all with a fresh role check and a confirmed ACK',
      () async {
        final f = _Fixture()..role = role;
        final chat = await f.chat();
        f.refreshToken();
        await chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'});
        expect(f.sends, 1);
        expect(
          f.nativeCalls
              .where((method) => method == 'getGroupMembersInfo')
              .length,
          greaterThanOrEqualTo(1),
        );
        expect(chat.items.single.status, 2);
      },
    );
  }

  test(
    'ordinary member mention does not require administrator authority',
    () async {
      final f = _Fixture()..role = 20;
      final chat = await f.chat();
      await chat.sendText('@成员 测试', mentions: {'peer': '成员'});
      expect(f.sends, 1);
      expect(f.nativeCalls, isNot(contains('getGroupMembersInfo')));
    },
  );

  test(
    '@all role lookup rejects another member identity despite admin role',
    () async {
      final f = _Fixture()..wrongMember = true;
      final chat = await f.chat();
      expect(
        await _outcome(chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'})),
        isNotNull,
      );
      expect(f.sends, 0);
    },
  );

  for (final change in ['account', 'leave', 'network']) {
    test('@all role response after $change cannot authorize send', () async {
      final f = _Fixture();
      final chat = await f.chat();
      f.onRole = () async {
        if (change == 'account') f.switchAccount();
        if (change == 'leave') {
          f.im.recordGroupAccess('group', GroupAccessState.left);
        }
        if (change == 'network') throw PlatformException(code: 'network');
      };
      expect(
        await _outcome(chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'})),
        isNotNull,
      );
      expect(f.sends, 0);
    });
  }

  test(
    '@all is rechecked at native dispatch, not only before queuing',
    () async {
      final f = _Fixture();
      final chat = await f.chat();
      var roleChecks = 0;
      f.onRole = () async {
        if (++roleChecks == 2) f.role = 20;
      };
      expect(
        await _outcome(chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'})),
        isNotNull,
      );
      expect(roleChecks, 2);
      expect(f.sends, 0);
    },
  );

  testWidgets('cancelling the group-avatar picker uploads nothing', (
    tester,
  ) async {
    final f = _Fixture()..pickerCancelled = true;
    await _mount(tester, GroupDetailPage(app: f.app, groupId: 'group'));
    await tester.ensureVisible(find.text('更换群头像'));
    await tester.tap(find.text('更换群头像'));
    await tester.pumpAndSettle();
    expect(f.pickerCalls, 1);
    expect(f.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test(
    'late ACK during @all retry authorization is not replaced or resent',
    () async {
      final f = _Fixture();
      final chat = await f.chat();
      final failed = f.mention(3);
      chat.items = [failed];
      chat.failed.add(failed.clientMsgID!);
      f.onRole = () async {
        chat.items = [f.mention(2)];
      };
      await _outcome(chat.retryFailed(failed));
      expect(f.sends, 0);
      expect(chat.items.single.status, 2);
    },
  );

  test(
    'late ACK during final @all authorization suppresses duplicate dispatch',
    () async {
      final f = _Fixture();
      final chat = await f.chat();
      var checks = 0;
      f.onRole = () async {
        if (++checks == 2) chat.items = [f.mention(2)];
      };
      await chat.sendText('@所有人 测试', mentions: {'AtAllTag': '所有人'});
      expect(f.sends, 0);
      expect(chat.items.single.status, 2);
    },
  );

  test('generic @all resend also respects a late confirmed row', () async {
    final f = _Fixture();
    final chat = await f.chat();
    final failed = f.mention(3);
    chat.items = [failed];
    chat.failed.add(failed.clientMsgID!);
    var roleChecks = 0;
    f.onRole = () async {
      if (++roleChecks == 1) chat.items = [f.mention(2)];
    };
    await _outcome(chat.send(failed));
    expect(f.sends, 0);
    expect(chat.items.single.status, 2);
  });
}
