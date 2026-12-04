import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import 'custom_messages.dart';
import 'social_service.dart';

bool hasGroupReadStats(
  Message message,
  ConversationInfo conversation,
  String self,
) =>
    (conversation.groupID ?? '').isNotEmpty &&
    message.groupID == conversation.groupID &&
    message.sendID == self &&
    !isRevokeNotice(message) &&
    message.attachedInfoElem?.groupHasReadInfo != null;

String messageDeliveryStatus(Message message, {required bool group}) {
  if (message.status == 1) return '发送中';
  if (message.status == 3) return '发送失败';
  if (!group) return message.isRead == true ? '已读' : '未读';
  final reads = message.attachedInfoElem?.groupHasReadInfo;
  if (reads != null) {
    return '已读 ${reads.hasReadCount ?? 0} · 未读 ${reads.unreadCount ?? 0}';
  }
  return '已发送';
}

class GroupReadStatus {
  GroupReadStatus.fromJson(Json value)
    : readCount = max(0, intValue(value['hasReadCount'])),
      unreadCount = max(0, intValue(value['unreadCount'])),
      readIds = _ids(value['readUserIDs']),
      unreadIds = _ids(value['unreadUserIDs']);
  final int readCount, unreadCount;
  final List<String> readIds, unreadIds;
  static List<String> _ids(dynamic value) => value is List
      ? value.whereType<String>().where((id) => id.isNotEmpty).toSet().toList()
      : [];
  Json get counts => {'hasReadCount': readCount, 'unreadCount': unreadCount};
}

/// Uses the existing OpenIM extension, including its IM-token authentication.
/// This is intentionally separate from the business API's Bearer envelope.
class GroupMessageService {
  GroupMessageService(this.app);
  final AppController app;

  Future<GroupReadStatus> readStatus(
    Message message,
    ConversationInfo conversation,
  ) async {
    final self = app.im.userId, generation = app.vault.generation;
    final groupId = conversation.groupID ?? '';
    if (groupId.isEmpty ||
        message.groupID != groupId ||
        message.sendID != self ||
        (message.seq ?? 0) <= 0 ||
        isRevokeNotice(message) ||
        !app.im.ready) {
      throw const ApiError('只能查看自己在当前群发送的有效消息');
    }
    await app.api.origins.initialize();
    final token = app.vault.session?.imToken ?? '';
    if (token.isEmpty ||
        generation != app.vault.generation ||
        app.im.userId != self) {
      throw const ApiError('登录状态已改变，请重新进入聊天');
    }
    try {
      final response = await app.api.dio.post(
        app.api.origins.api
            .resolve('/msg/get_group_message_read_status')
            .toString(),
        data: {
          'conversationID': conversation.conversationID,
          'groupID': groupId,
          'seq': message.seq,
        },
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 15),
          headers: {
            'Content-Type': 'application/json',
            'token': token,
            'operationID':
                'linkx_${DateTime.now().microsecondsSinceEpoch}_${Random.secure().nextInt(1 << 32)}',
          },
        ),
      );
      if (generation != app.vault.generation || app.im.userId != self) {
        throw const ApiError('登录状态已改变，请重新进入聊天');
      }
      if ((response.statusCode ?? 0) < 200 ||
          (response.statusCode ?? 0) >= 300) {
        throw ApiError('阅读情况获取失败（HTTP ${response.statusCode}）');
      }
      final payload = objectMap(
        response.data is String ? jsonDecode(response.data) : response.data,
      );
      if (payload['errCode'] != 0) throw const ApiError('阅读情况暂不可用，或群权限已改变');
      final data = objectMap(payload['data']);
      if (data['clientMsgID'] != message.clientMsgID ||
          data['hasReadCount'] is! num ||
          data['unreadCount'] is! num) {
        throw const ApiError('阅读情况响应不匹配，请重试');
      }
      return GroupReadStatus.fromJson(data);
    } on DioException {
      throw const ApiError('无法同步阅读情况，请检查网络后重试');
    } on FormatException {
      throw const ApiError('阅读情况响应不完整，请重试');
    }
  }

  Future<bool> canAdminRevoke(
    Message message,
    ConversationInfo conversation,
  ) async {
    try {
      if (message.sendID == app.im.userId) return false;
      await authorizeRevoke(message, conversation);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> authorizeRevoke(
    Message message,
    ConversationInfo conversation,
  ) async {
    final self = app.im.userId, generation = app.vault.generation;
    bool current() =>
        app.im.ready &&
        app.im.userId == self &&
        generation == app.vault.generation;
    if (!current() ||
        (message.clientMsgID ?? '').isEmpty ||
        isRevokeNotice(message) ||
        [1, 3].contains(message.status)) {
      throw const ApiError('该消息当前不能撤回');
    }
    if (message.sendID == self) return;
    final groupId = conversation.groupID ?? '';
    if (groupId.isEmpty ||
        message.groupID != groupId ||
        (message.sendID ?? '').isEmpty) {
      throw const ApiError('不能撤回对方的单聊消息');
    }
    // Never trust the role cached when the menu was opened. Query it again at
    // execution time; a demoted admin cannot use a stale moderation action.
    final role = await SocialService(app).groupRole(groupId);
    if (!current() || role < 60) throw const ApiError('群管理权限已失效');
    final members = await app.im.sdk.groupManager.getGroupMembersInfo(
      groupID: groupId,
      userIDList: [message.sendID!],
    );
    final target = members
        .where(
          (member) =>
              member.groupID == groupId && member.userID == message.sendID,
        )
        .firstOrNull;
    if (!current() ||
        target == null ||
        !canManageGroupMember(role, target.roleLevel ?? 0, self: false)) {
      throw const ApiError('不能撤回该成员的消息');
    }
  }
}
