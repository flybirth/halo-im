import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../im/chat_controller.dart';

class IncomingNotice {
  const IncomingNotice({
    required this.conversationId,
    required this.title,
    required this.body,
  });

  final String conversationId;
  final String title;
  final String body;
}

const _visibleMessageTypes = {
  101,
  102,
  103,
  104,
  105,
  106,
  107,
  108,
  109,
  110,
  114,
  115,
};

/// A banner for a message that just arrived while this app is open.
/// History replayed on the same stream must not raise one.
IncomingNotice? incomingMessageNotice({
  required bool android,
  required bool foreground,
  required String self,
  required Message message,
  required Iterable<ConversationInfo> conversations,
  required String openConversation,
  required int watchingSinceMs,
}) {
  if (!android || !foreground || self.isEmpty) return null;
  if (message.sendID == null || message.sendID == self) return null;
  final type = message.contentType;
  if (type == null || !_visibleMessageTypes.contains(type)) return null;
  final sent = message.sendTime ?? message.createTime ?? 0;
  if (sent <= 0 || sent < watchingSinceMs - 15000) return null;
  ConversationInfo? row;
  for (final item in conversations) {
    if (belongsToConversation(message, item, self)) {
      row = item;
      break;
    }
  }
  if (row != null && (row.recvMsgOpt ?? 0) != 0) return null;
  final conversationId = row?.conversationID ?? _conversationId(message, self);
  if (conversationId.isEmpty || conversationId == openConversation) return null;
  final summary = messageSummary(message).trim();
  if (summary.isEmpty) return null;
  final sender = (message.senderNickname ?? '').trim();
  final named = (row?.showName ?? '').trim();
  final group = (message.groupID ?? '').isNotEmpty;
  return IncomingNotice(
    conversationId: conversationId,
    title: named.isNotEmpty ? named : (sender.isNotEmpty ? sender : 'Halo'),
    body: group && sender.isNotEmpty ? '$sender: $summary' : summary,
  );
}

String _conversationId(Message message, String self) {
  final group = message.groupID ?? '';
  if (group.isNotEmpty) {
    return message.sessionType == 2 ? 'g_$group' : 'sg_$group';
  }
  final send = message.sendID ?? '';
  final recv = message.recvID ?? '';
  final peer = send == self ? recv : send;
  if (peer.isEmpty) return '';
  final pair = [self, peer]..sort();
  return 'si_${pair.join('_')}';
}
