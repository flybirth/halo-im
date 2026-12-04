import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/custom_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('all bundled stickers preserve legacy wire format', () async {
    final stickers = jsonDecode(
      await rootBundle.loadString('assets/content/stickers.json'),
    ) as List;
    expect(stickers.length, 24);
    for (final sticker in stickers) {
      expect(customKind(Map<String, dynamic>.from(sticker)), 'sticker');
      expect(sticker['pack_id'], 'linkx-classic');
      expect(sticker['version'], 1);
    }
  });
  test('custom cards require expected discriminator and protocol', () {
    expect(
      customKind({'customType': 220, 'protocol': 'linkx.meeting.invite.v1'}),
      'meeting',
    );
    expect(
      customKind({'customType': 230, 'protocol': 'linkx.live.invite.v1'}),
      'live',
    );
    expect(customKind({'customType': 200, 'callType': 'c100'}), 'call');
    expect(customKind({'customType': 220, 'protocol': 'unexpected'}), '');
    expect(
      customKind({
        'type': 'ordinary_red_packet',
        'packet_id': 'a' * 32,
        'greeting': '恭喜发财，大吉大利',
      }),
      'packet',
    );
  });
  test('bad custom JSON does not break message list', () {
    for (final raw in ['', '{', '[]', 'null']) {
      expect(
        customData(
          Message(contentType: 110, customElem: CustomElem(data: raw)),
        ),
        isEmpty,
      );
    }
  });
  test('call results are named in the conversation list', () {
    String preview(Map<String, dynamic> data, [String? description]) =>
        messageSummary(
          Message(
            contentType: 110,
            customElem: CustomElem(
              data: jsonEncode({'customType': 200, ...data}),
              description: description,
            ),
          ),
        );
    expect(
      preview({'callType': 'c101', 'result': 'no_reply', 'duration': 0}),
      '语音通话 · 未接听',
    );
    expect(
      preview({
        'callType': 'c100',
        'result': 'cancel',
        'duration': 0,
      }, '查看通话记录'),
      '视频通话 · 已取消',
    );
    expect(preview({'callType': 'c100', 'result': 'reject'}), '视频通话 · 已拒绝');
    expect(preview({'callType': 'c101', 'result': 'busy'}), '语音通话 · 忙线');
    expect(
      preview({'callType': 'c101', 'result': 'connection_lost'}),
      '语音通话 · 网络中断',
    );
    expect(
      preview({'callType': 'c100', 'result': 'hangup', 'duration': 65}),
      '视频通话 · 通话时长 1:05',
    );
    expect(
      messageSummary(
        Message(
          contentType: 110,
          customElem: CustomElem(data: '{"customType":210}'),
        ),
      ),
      '[自定义消息]',
    );
    expect(
      messageSummary(
        Message(
          contentType: 110,
          customElem: CustomElem(
            data: jsonEncode({
              'type': 'ordinary_red_packet',
              'packet_id': 'a' * 32,
              'greeting': '恭喜发财，大吉大利',
            }),
            description: 'USDT红包',
          ),
        ),
      ),
      '[USDT红包]',
    );
    expect(
      callRecordText({'callType': 'c101', 'result': 'no_reply'}).detail,
      '未接听',
    );
  });
  test('system notifications preserve human-readable legacy tips', () {
    final message = Message(
      contentType: 1509,
      notificationElem: NotificationElem(detail: '{"defaultTips":"已邀请新成员"}'),
    );
    expect(notificationText(message), '已邀请新成员');
  });
  test('recall notices use the stored revoke detail instead of 系统通知', () {
    Message recall(Map<String, dynamic> detail) => Message(
      contentType: 2101,
      notificationElem: NotificationElem(detail: jsonEncode(detail)),
    );
    expect(
      messageSummary(
        recall({
          'revokerID': 'me',
          'revokerNickname': '俊',
          'sourceMessageSendID': 'me',
        }),
        selfUserId: 'me',
      ),
      '你撤回了一条消息',
    );
    expect(
      notificationText(
        recall({
          'revokerID': 'other',
          'revokerNickname': '张三',
          'sourceMessageSendID': 'other',
        }),
        selfUserId: 'me',
      ),
      '张三撤回了一条消息',
    );
    expect(
      notificationText(
        recall({
          'revokerUserID': 'other',
          'clientMsgID': 'm1',
          'sesstionType': 1,
        }),
      ),
      '撤回了一条消息',
    );
    expect(
      notificationText(
        recall({
          'revokerID': 'admin',
          'revokerNickname': '群主',
          'sourceMessageSendID': 'member',
          'sourceMessageSenderNickname': '李四',
          'isAdminRevoke': true,
        }),
        selfUserId: 'me',
      ),
      '群主撤回了 李四 的一条消息',
    );
    expect(
      notificationText(Message(contentType: 2101)),
      '撤回了一条消息',
    );
    expect(
      notificationText(
        Message(
          contentType: 1599,
          notificationElem: NotificationElem(detail: '{}'),
        ),
      ),
      '系统通知',
    );
  });
}
