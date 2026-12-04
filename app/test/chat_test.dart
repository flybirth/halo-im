import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/im/chat_controller.dart';

void main() {
  test('single chat filters self/peer correctly, excluding unrelated and group events', () {
    final conversation = ConversationInfo(
      conversationID: 'single',
      userID: 'peer',
    );
    expect(
      belongsToConversation(
        Message(sendID: 'peer', recvID: 'self'),
        conversation,
        'self',
      ),
      isTrue,
    );
    expect(
      belongsToConversation(
        Message(sendID: 'self', recvID: 'peer'),
        conversation,
        'self',
      ),
      isTrue,
    );
    expect(
      belongsToConversation(
        Message(sendID: 'someone', recvID: 'peer'),
        conversation,
        'self',
      ),
      isFalse,
    );
    expect(
      belongsToConversation(
        Message(sendID: 'peer', recvID: 'self', groupID: 'group'),
        conversation,
        'self',
      ),
      isFalse,
    );
  });
  test('group chat filters by group id', () {
    final conversation = ConversationInfo(
      conversationID: 'group',
      groupID: 'g1',
    );
    expect(
      belongsToConversation(Message(groupID: 'g1'), conversation, 'self'),
      isTrue,
    );
    expect(
      belongsToConversation(Message(groupID: 'g2'), conversation, 'self'),
      isFalse,
    );
  });
  test('history, optimistic send and acknowledgement merge without duplicate bubbles', () {
    final old = Message(clientMsgID: 'a', sendTime: 20, status: 1);
    final ack = Message(clientMsgID: 'a', sendTime: 20, status: 2);
    final merged = mergeMessages([
      old,
      Message(clientMsgID: 'b', sendTime: 10),
      ack,
    ]);
    expect(merged.map((e) => e.clientMsgID), ['b', 'a']);
    expect(merged.last.status, 2);
  });
}
