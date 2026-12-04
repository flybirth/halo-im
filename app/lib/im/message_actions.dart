import 'dart:convert';

import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import 'action_session.dart';
import 'chat_controller.dart';
import 'openim_service.dart';

Json favoritePayload(Message message, ConversationInfo conversation) {
  final snapshot = message.toJson();
  snapshot.remove('localMediaPath');
  snapshot.remove('uploadProgress');
  return {
    'source_message_id': message.serverMsgID ?? message.clientMsgID,
    'source_conversation_id': conversation.conversationID,
    'source_conversation_type': conversation.conversationType,
    'source_conversation_name': conversation.showName ?? '',
    'sender_id': message.sendID ?? '',
    'sender_name': message.senderNickname ?? '',
    'sender_face_url': message.senderFaceUrl ?? '',
    'content_type': message.contentType ?? 0,
    'content_summary': messageSummary(message),
    'message_snapshot': snapshot,
  };
}

class MessageActions {
  MessageActions(this.app) : _session = ImActionSession(app);
  final AppController app;
  final ImActionSession _session;
  bool _forwarding = false;
  final _submittedForwards = <(String, String)>{};
  bool get current {
    try {
      _session.check(requireReady: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> favorite(Message message, ConversationInfo conversation) async {
    _session.check(requireReady: false);
    await app.api.post(
      '/front/api/favorite/add',
      favoritePayload(message, conversation),
    );
    _session.check(requireReady: false);
  }

  Future<void> delete(Message message, ConversationInfo conversation) async {
    _session.check();
    final id = message.clientMsgID;
    if (id == null || id.isEmpty) return;
    await app.im.sdk.messageManager.deleteMessageFromLocalAndSvr(
      conversationID: conversation.conversationID,
      clientMsgID: id,
    );
    _session.check(requireReady: false);
    app.im.invalidations.add(null);
    await app.im.refreshConversations();
    _session.check(requireReady: false);
  }

  Future<void> forward(Message message, ConversationInfo target) async {
    _session.check();
    // Freeze recipients before asynchronous native preparation. A live list
    // row must not redirect an already-confirmed forward to another target.
    final destination = ConversationInfo.fromJson(target.toJson());
    final groupId = destination.groupID ?? '';
    final userId = destination.userID ?? '';
    final sourceId = message.clientMsgID ?? '';
    final key = (sourceId, destination.conversationID);
    if (sourceId.isEmpty ||
        message.status != 2 ||
        destination.conversationID.isEmpty ||
        (groupId.isEmpty == userId.isEmpty) ||
        !(groupId.isNotEmpty
            ? [2, 3].contains(destination.conversationType)
            : destination.conversationType == 1)) {
      throw const ApiError('消息或转发对象不完整，请重新选择');
    }
    if (_forwarding || _submittedForwards.contains(key)) {
      throw const ApiError('转发已提交，请先查看聊天记录，避免重复发送');
    }
    _forwarding = true;
    try {
      void checkDestination() {
        _session.check();
        if (groupId.isNotEmpty) {
          switch (app.im.groupAccess(groupId)) {
            case GroupAccessState.left:
              throw const ApiError('无法在已退出群聊中发送消息');
            case GroupAccessState.dismissed:
              throw const ApiError('群聊已解散，无法发送消息');
            case GroupAccessState.unknown:
              throw const ApiError('群成员状态尚未确认，请稍后重试');
            case GroupAccessState.member:
              break;
          }
        }
      }

      if (groupId.isNotEmpty) {
        // Do not revive a locally known departure. Unknown/member destinations
        // are checked against the existing authoritative membership endpoint.
        final access = app.im.groupAccess(groupId);
        if (access == GroupAccessState.left ||
            access == GroupAccessState.dismissed) {
          checkDestination();
        }
        await app.im.checkGroupAccess(groupId, force: true);
      }
      checkDestination();
      final forwarded = await app.im.sdk.messageManager.createForwardMessage(
        message: message,
      );
      checkDestination();
      if ((forwarded.clientMsgID ?? '').isEmpty ||
          forwarded.clientMsgID == sourceId) {
        throw const ApiError('转发消息未能准备完成，内容未发送');
      }
      forwarded
        ..sendID = _session.owner
        ..recvID = destination.userID
        ..groupID = destination.groupID;
      // Native delivery can succeed even if its acknowledgement is lost. Keep
      // this fence after an uncertain failure; never silently recreate/resend.
      _submittedForwards.add(key);
      final sent = await app.im.sdk.messageManager.sendMessage(
        message: forwarded,
        userID: destination.userID,
        groupID: destination.groupID,
        offlinePushInfo: OfflinePushInfo(
          title: '新消息',
          desc: '',
          iOSPushSound: 'linkx-message.wav',
          ex: jsonEncode({
            'conversationID': destination.conversationID,
            'conversationType': destination.conversationType,
            'userID': userId,
            'groupID': groupId,
          }),
        ),
      );
      _session.check();
      if (sent.clientMsgID != forwarded.clientMsgID ||
          sent.status != 2 ||
          sent.sendID != _session.owner ||
          !belongsToConversation(sent, destination, _session.owner)) {
        throw const ApiError('转发结果尚未确认，请先查看聊天记录，避免重复发送');
      }
    } finally {
      _forwarding = false;
    }
  }
}
