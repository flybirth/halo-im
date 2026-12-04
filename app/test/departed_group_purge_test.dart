import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/im/purged_groups.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a purged group stays hidden until the user rejoins', () async {
    final root = await Directory.systemTemp.createTemp('linkx-purged');
    addTearDown(() async {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final store = PurgedGroupIds(directory: () async => root);
    final im =
        OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: store)
          ..ready = true
          ..userId = 'self';
    addTearDown(im.dispose);
    final deleted = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          deleted.add(call.method);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
    });
    final row = ConversationInfo(
      conversationID: 'sg_group',
      groupID: 'group',
      showName: '已退出的群',
      latestMsgSendTime: 10,
    );
    im.recordGroupAccess('group', GroupAccessState.left);
    im.conversations = [row];
    await im.deleteDepartedGroupConversation(row);
    expect(deleted, ['deleteConversationAndDeleteAllMsg']);
    expect(im.conversations, isEmpty);
    expect(await store.read('self'), {'group'});

    im.acceptConversationChanges([
      ConversationInfo(
        conversationID: 'sg_group',
        groupID: 'group',
        showName: '已退出的群',
        latestMsgSendTime: 20,
      ),
    ]);
    expect(im.conversations, isEmpty);
    expect(deleted, [
      'deleteConversationAndDeleteAllMsg',
      'deleteConversationAndDeleteAllMsg',
    ]);

    final restarted =
        OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: store)
          ..ready = true
          ..userId = 'self';
    addTearDown(restarted.dispose);
    await restarted.restorePurgedGroups();
    restarted.recordGroupAccess('group', GroupAccessState.left);
    restarted.acceptConversationChanges([row]);
    expect(restarted.conversations, isEmpty);

    restarted.recordGroupAccess('group', GroupAccessState.member);
    for (var i = 0; i < 20; i++) {
      if ((await store.read('self')).isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await store.read('self'), isEmpty);
    restarted.acceptConversationChanges([row]);
    expect(restarted.conversations.single.conversationID, 'sg_group');
  });

  test('removal hides the group and a later message cannot restore it', () async {
    final root = await Directory.systemTemp.createTemp('linkx-purged');
    addTearDown(() async {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final store = PurgedGroupIds(directory: () async => root);
    final im =
        OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: store)
          ..ready = true
          ..userId = 'self';
    addTearDown(im.dispose);
    final deleted = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          deleted.add(call.method);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
    });
    final row = ConversationInfo(
      conversationID: 'sg_group',
      groupID: 'group',
      showName: '被移出的群',
      latestMsgSendTime: 10,
    );
    im.conversations = [
      row,
      ConversationInfo(conversationID: 'si_friend', showName: '好友'),
    ];
    im.recordGroupAccess('group', GroupAccessState.left);
    expect(im.conversations.map((item) => item.conversationID), ['si_friend']);
    expect(deleted, ['deleteConversationAndDeleteAllMsg']);
    im.acceptConversationChanges([
      ConversationInfo(
        conversationID: 'sg_group',
        groupID: 'group',
        showName: '被移出的群',
        latestMsgSendTime: 30,
      ),
    ]);
    expect(im.conversations.map((item) => item.conversationID), ['si_friend']);
    var saved = <String>{};
    for (var i = 0; i < 20; i++) {
      saved = await store.read('self');
      if (saved.contains('group')) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(saved, {'group'});
    im.recordGroupAccess('home', GroupAccessState.member);
    im.acceptConversationChanges([
      ConversationInfo(conversationID: 'sg_home', groupID: 'home'),
    ]);
    expect(
      im.conversations.map((item) => item.conversationID).toSet(),
      {'si_friend', 'sg_home'},
    );
  });

  test('a group the user is still in cannot use the departed delete', () async {
    final im = OpenImService(ApiFixture((_) => ok()).origins, 2)
      ..ready = true
      ..userId = 'self';
    addTearDown(im.dispose);
    im.recordGroupAccess('group', GroupAccessState.member);
    expect(
      () => im.deleteDepartedGroupConversation(
        ConversationInfo(conversationID: 'sg_group', groupID: 'group'),
      ),
      throwsStateError,
    );
  });

  test(
    'unknown membership hides a purged group without deleting messages',
    () async {
      final root = await Directory.systemTemp.createTemp('linkx-purged');
      addTearDown(() async {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final store = PurgedGroupIds(directory: () async => root);
      await store.add('self', 'group');
      final im =
          OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: store)
            ..ready = true
            ..userId = 'self';
      addTearDown(im.dispose);
      final deleted = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            deleted.add(call.method);
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(im.sdk.channel, null);
      });
      final row = ConversationInfo(
        conversationID: 'sg_group',
        groupID: 'group',
      );
      await im.restorePurgedGroups();
      im.acceptConversationChanges([row]);
      expect(im.conversations, isEmpty);
      expect(deleted, isEmpty);

      im.recordGroupAccess('group', GroupAccessState.left);
      im.acceptConversationChanges([row]);
      expect(im.conversations, isEmpty);
      expect(deleted, ['deleteConversationAndDeleteAllMsg']);
    },
  );

  test(
    'a rejoin recorded before the purge file loads clears that file',
    () async {
      final root = await Directory.systemTemp.createTemp('linkx-purged');
      addTearDown(() async {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final store = PurgedGroupIds(directory: () async => root);
      await store.add('self', 'group');
      final im =
          OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: store)
            ..ready = true
            ..userId = 'self';
      addTearDown(im.dispose);
      im.recordGroupAccess('group', GroupAccessState.member);
      await im.restorePurgedGroups();
      var saved = {'group'};
      for (var i = 0; i < 20; i++) {
        saved = await PurgedGroupIds(directory: () async => root).read('self');
        if (saved.isEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(saved, isEmpty);
      final fresh = PurgedGroupIds(directory: () async => root);
      final restarted =
          OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: fresh)
            ..ready = true
            ..userId = 'self';
      addTearDown(restarted.dispose);
      await restarted.restorePurgedGroups();
      restarted.acceptConversationChanges([
        ConversationInfo(conversationID: 'sg_group', groupID: 'group'),
      ]);
      expect(restarted.conversations.single.conversationID, 'sg_group');
    },
  );

  test('a failed purge write keeps the previous saved list', () async {
    final root = await Directory.systemTemp.createTemp('linkx-purged');
    addTearDown(() async {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final store = PurgedGroupIds(directory: () async => root);
    await store.add('self', 'kept');
    final dir = Directory('${root.path}/linkx-purged-groups');
    final locked = await Process.run('chmod', ['555', dir.path]);
    expect(locked.exitCode, 0);
    try {
      await expectLater(store.add('self', 'new'), throwsA(anything));
      expect(await store.read('self'), {'kept'});
    } finally {
      await Process.run('chmod', ['755', dir.path]);
    }
    final fresh = PurgedGroupIds(directory: () async => root);
    expect(await fresh.read('self'), {'kept'});
  });

  test('list delete remembers a left group and leaves a current chat alone', () async {
    final root = await Directory.systemTemp.createTemp('linkx-purged');
    addTearDown(() async {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final store = PurgedGroupIds(directory: () async => root);
    final im =
        OpenImService(ApiFixture((_) => ok()).origins, 2, purgedGroups: store)
          ..ready = true
          ..userId = 'self';
    addTearDown(im.dispose);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
    });
    im
      ..recordGroupAccess('left-group', GroupAccessState.left)
      ..recordGroupAccess('home-group', GroupAccessState.member)
      ..conversations = [
        ConversationInfo(conversationID: 'sg_left', groupID: 'left-group'),
        ConversationInfo(conversationID: 'sg_home', groupID: 'home-group'),
        ConversationInfo(conversationID: 'si_friend'),
      ];
    final result = await im.processConversations([
      'sg_left',
      'sg_home',
      'si_friend',
    ], delete: true);
    expect(result.completed, {'sg_left', 'sg_home', 'si_friend'});
    expect(result.failed, isEmpty);
    expect(await store.read('self'), {'left-group'});
    im.acceptConversationChanges([
      ConversationInfo(conversationID: 'sg_left', groupID: 'left-group'),
      ConversationInfo(conversationID: 'sg_home', groupID: 'home-group'),
      ConversationInfo(conversationID: 'si_friend'),
    ]);
    expect(
      im.conversations.map((item) => item.conversationID).toSet(),
      {'sg_home', 'si_friend'},
    );
  });

  test('unknown membership still hides a purged group', () {
    expect(
      departedGroupStaysHidden(
        groupId: 'group',
        purged: {'group'},
        memberAgain: false,
      ),
      isTrue,
    );
    expect(
      departedGroupStaysHidden(
        groupId: 'group',
        purged: {'group'},
        memberAgain: true,
      ),
      isFalse,
    );
    expect(
      departedGroupStaysHidden(
        groupId: 'other',
        purged: {'group'},
        memberAgain: false,
      ),
      isFalse,
    );
  });
}
