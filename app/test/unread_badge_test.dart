import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/notifications/message_notice.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Message text(String from, String body, {int? sent, String? group}) => Message(
    contentType: 101,
    sendID: from,
    recvID: 'self',
    groupID: group,
    sessionType: group == null ? 1 : 3,
    sendTime: sent ?? DateTime.now().millisecondsSinceEpoch,
    senderNickname: '对方',
    textElem: TextElem(content: body),
  );

  test('a live message notifies unless it is open, muted, old, or ours', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final conversations = [
      ConversationInfo(
        conversationID: 'si_peer_self',
        showName: '对方',
        unreadCount: 1,
      ),
      ConversationInfo(
        conversationID: 'sg_quiet',
        groupID: 'quiet',
        showName: '免打扰',
        unreadCount: 4,
        recvMsgOpt: 2,
      ),
    ];
    IncomingNotice? notice(Message message, {String open = ''}) =>
        incomingMessageNotice(
          android: true,
          foreground: true,
          self: 'self',
          message: message,
          conversations: conversations,
          openConversation: open,
          watchingSinceMs: now,
        );

    final live = notice(text('peer', '在吗'));
    expect(live?.conversationId, 'si_peer_self');
    expect(live?.title, '对方');
    expect(live?.body, '在吗');
    expect(notice(text('peer', '在吗'), open: 'si_peer_self'), isNull);
    expect(notice(text('self', '自己')), isNull);
    expect(notice(text('peer', '旧的', sent: now - 60000)), isNull);
    expect(notice(text('peer', '群里', group: 'quiet')), isNull);
    expect(notice(text('peer', '图片', group: 'room'))?.body, '对方: 图片');
    expect(
      incomingMessageNotice(
        android: true,
        foreground: false,
        self: 'self',
        message: text('peer', '在吗'),
        conversations: conversations,
        openConversation: '',
        watchingSinceMs: now,
      ),
      isNull,
    );
  });

  test(
    'icon badge follows unread, including zero, and ignores a muted chat',
    () async {
      const channel = MethodChannel('test/unread-badge');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'status') {
          return {'state': 'connected', 'notification_permission': true};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final fixture = ApiFixture(
        (_) => ok({'ws_url': 'wss://notify.example.test/ws', 'token': 'token'}),
      );
      await fixture.vault.save(session());
      final im = OpenImService(fixture.origins, 1)..userId = 'self';
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
        ..authenticated = true;
      final push = PushController(
        app,
        channel: channel,
        android: true,
        ios: false,
      );
      addTearDown(() async {
        await push.stop();
        im.dispose();
      });

      await push.start(requestPermission: false);
      await Future<void>.delayed(Duration.zero);
      expect(calls.where((call) => call.method == 'setBadge'), isEmpty);

      im.conversations = [
        ConversationInfo(conversationID: 'si_peer_self', unreadCount: 2),
        ConversationInfo(
          conversationID: 'sg_quiet',
          unreadCount: 9,
          recvMsgOpt: 2,
        ),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(im.unreadCount.value, 2);
      expect(
        calls
            .where((call) => call.method == 'setBadge')
            .map((call) => call.arguments),
        [2],
      );

      im.conversations = [
        ConversationInfo(conversationID: 'si_peer_self', unreadCount: 0),
        ConversationInfo(
          conversationID: 'sg_quiet',
          unreadCount: 9,
          recvMsgOpt: 2,
        ),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(
        calls
            .where((call) => call.method == 'setBadge')
            .map((call) => call.arguments),
        [2, 0],
      );
      expect(
        calls
            .where((call) => call.method == 'clearConversationNotification')
            .single
            .arguments,
        'si_peer_self',
      );

      final beforeResume = calls
          .where((call) => call.method == 'setBadge')
          .length;
      push.foreground(false);
      push.foreground(true);
      await Future<void>.delayed(Duration.zero);
      expect(
        calls.where((call) => call.method == 'setBadge').length,
        beforeResume + 1,
      );
      expect(
        calls.where((call) => call.method == 'setBadge').last.arguments,
        0,
      );

      await push.enterConversation('si_peer_self');
      await push.enterConversation('sg_room');
      expect(
        calls
            .where((call) => call.method == 'setOpenConversation')
            .last
            .arguments,
        'sg_room',
      );
      await push.closeConversation('sg_room');
      expect(
        calls
            .where((call) => call.method == 'setOpenConversation')
            .last
            .arguments,
        'si_peer_self',
      );

      im.messages.add(text('peer', '在吗'));
      await Future<void>.delayed(Duration.zero);
      expect(calls.where((call) => call.method == 'notifyMessage'), isEmpty);

      await push.closeConversation('si_peer_self');
      im.messages.add(text('peer', '过来'));
      await Future<void>.delayed(Duration.zero);
      final notice = calls
          .where((call) => call.method == 'notifyMessage')
          .single;
      expect(notice.arguments['conversation_id'], 'si_peer_self');
      expect(notice.arguments['body'], '过来');
      expect(notice.arguments['user_id'], 'self');

      final marked = calls.length;
      await push.stop();
      im.conversations = [
        ConversationInfo(conversationID: 'si_peer_self', unreadCount: 5),
      ];
      im.messages.add(text('peer', '退出后'));
      await Future<void>.delayed(Duration.zero);
      expect(
        calls
            .skip(marked)
            .where(
              (call) =>
                  call.method == 'setBadge' || call.method == 'notifyMessage',
            ),
        isEmpty,
      );
    },
  );
}
