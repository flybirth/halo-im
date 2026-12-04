import 'dart:convert';

import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/send_diagnostics.dart';

class InvitationRecipient {
  const InvitationRecipient({
    required this.id,
    required this.name,
    required this.group,
    this.faceUrl = '',
  });
  final String id, name, faceUrl;
  final bool group;
  String get key => '${group ? 'group' : 'friend'}:$id';
}

/// Sends the existing custom invitation contract, with a new message identity
/// per recipient and the same identity on an explicit retry. Never auto-retry
/// an uncertain network result or continue a send under a different account.
class SessionInvitationSender {
  SessionInvitationSender(this.app, this.message, {this.diagnosticSink})
    : _generation = app.vault.generation,
      _epoch = app.im.sessionEpoch,
      _owner = app.vault.session?.userId;
  final AppController app;
  final Message message;
  final void Function(Map<String, Object> event)? diagnosticSink;
  final int _generation, _epoch;
  final String? _owner;
  final _messages = <String, Message>{};
  bool _disposed = false, _sending = false, _sent = false;
  final _allowed = <String>{};

  void dispose() => _disposed = true;

  void _check() {
    if (_disposed ||
        !app.authenticated ||
        !app.im.ready ||
        _owner == null ||
        _owner != app.vault.session?.userId ||
        _owner != app.im.userId ||
        _generation != app.vault.generation ||
        _epoch != app.im.sessionEpoch) {
      throw const ApiError('登录或消息连接已改变，请重新打开邀请页面');
    }
  }

  Future<List<InvitationRecipient>> load() async {
    _check();
    final values = await Future.wait([
      app.im.sdk.friendshipManager.getFriendList(filterBlack: true),
      app.im.sdk.groupManager.getJoinedGroupList(),
    ]);
    _check();
    final recipients = <String, InvitationRecipient>{};
    for (final friend in (values[0] as List).cast<FriendInfo>()) {
      final id = friend.userID ?? '';
      if (id.isEmpty || id == _owner) continue;
      final remark = friend.remark?.trim() ?? '';
      final recipient = InvitationRecipient(
        id: id,
        name: remark.isNotEmpty ? remark : friend.nickname ?? '好友',
        group: false,
        faceUrl: friend.faceURL ?? '',
      );
      recipients[recipient.key] = recipient;
    }
    for (final group in (values[1] as List).cast<GroupInfo>()) {
      final id = group.groupID;
      if (id.isEmpty || ![0, 3].contains(group.status)) continue;
      final recipient = InvitationRecipient(
        id: id,
        name: group.groupName ?? '群聊',
        group: true,
        faceUrl: group.faceURL ?? '',
      );
      recipients[recipient.key] = recipient;
    }
    _allowed
      ..clear()
      ..addAll(recipients.keys);
    return recipients.values.toList();
  }

  Future<void> _checkRecipient(
    InvitationRecipient recipient,
    SendDiagnostics trace,
  ) async {
    final sdk = app.im.sdk;
    if (!_allowed.contains(recipient.key)) throw const ApiError('请刷新后重新选择邀请对象');
    if (recipient.group) {
      trace.enter(SendStage.inviteGroupMember);
      final members = await sdk.groupManager.getGroupMembersInfo(
        groupID: recipient.id,
        userIDList: [_owner!],
      );
      _check();
      final member = members
          .where((row) => row.groupID == recipient.id && row.userID == _owner)
          .firstOrNull;
      if (member == null || (member.roleLevel ?? 0) < 20) {
        throw const ApiError('你已不在该群，无法发送邀请');
      }
      trace.enter(SendStage.inviteGroupInfo);
      final groups = await sdk.groupManager.getGroupsInfo(
        groupIDList: [recipient.id],
      );
      _check();
      final group = groups
          .where((row) => row.groupID == recipient.id)
          .firstOrNull;
      if (group == null || ![0, 3].contains(group.status)) {
        throw const ApiError('该群当前不可发送消息');
      }
      if ((member.muteEndTime ?? 0) >
              DateTime.now().millisecondsSinceEpoch ~/ 1000 ||
          (group.status == 3 && (member.roleLevel ?? 0) < 60)) {
        throw const ApiError('当前处于禁言状态，无法向该群发送邀请');
      }
    } else {
      trace.enter(SendStage.inviteFriendCheck);
      final relations = await sdk.friendshipManager.checkFriend(
        userIDList: [recipient.id],
      );
      _check();
      if (!relations.any(
        (row) => row.userID == recipient.id && row.result == 1,
      )) {
        throw const ApiError('好友关系已改变，请刷新后重试');
      }
      trace.enter(SendStage.inviteBlacklist);
      final blocked = await sdk.friendshipManager.getBlacklist();
      _check();
      if (blocked.any((row) => row.userID == recipient.id)) {
        throw const ApiError('无法向黑名单中的联系人发送邀请');
      }
    }
  }

  Future<void> send(InvitationRecipient recipient) async {
    _check();
    if (_sending || _sent) throw const ApiError('邀请正在发送或已发送，请勿重复操作');
    _sending = true;
    final trace = SendDiagnostics(sink: diagnosticSink)
      ..contentType = 110
      ..retry = _messages.containsKey(recipient.key)
      ..enter(SendStage.inviteRecipient);
    try {
      await _checkRecipient(recipient, trace);
      _check();
      var outgoing = _messages[recipient.key];
      if (outgoing == null) {
        trace.enter(SendStage.inviteCreate);
        final custom = message.customElem;
        if (message.contentType != 110 ||
            custom == null ||
            custom.data == null ||
            custom.data!.trim().isEmpty) {
          throw const ApiError('邀请信息不完整，请返回后重新打开邀请');
        }
        // This is a NEW invitation, not a forward of a delivered message.
        // Match the shipped client: createCustomMessage -> sendMessage.
        // The Flutter forward wrapper JSON-decodes the native string without
        // checking it. Do not route a new, unsent draft through that API.
        outgoing = await app.im.sdk.messageManager.createCustomMessage(
          data: custom.data!,
          extension: custom.extension ?? '',
          description: custom.description ?? '',
        );
        _check();
        if ((outgoing.clientMsgID ?? '').trim().isEmpty ||
            outgoing.contentType != 110 ||
            outgoing.customElem?.data != custom.data) {
          throw const ApiError('邀请未能准备完成，内容未发送，请重新打开邀请');
        }
        _messages[recipient.key] = outgoing;
      }
      trace.enter(SendStage.inviteSend);
      final result = await app.im.sdk.messageManager.sendMessage(
        message: outgoing,
        userID: recipient.group ? null : recipient.id,
        groupID: recipient.group ? recipient.id : null,
        offlinePushInfo: OfflinePushInfo(
          title: '新消息',
          desc: '',
          iOSPushSound: 'linkx-message.wav',
          ex: jsonEncode({
            'conversationType': recipient.group ? 3 : 1,
            'userID': recipient.group ? '' : recipient.id,
            'groupID': recipient.group ? recipient.id : '',
          }),
        ),
      );
      _check();
      trace.enter(SendStage.inviteAcknowledge);
      if (result.status != 2) throw const ApiError('发送结果尚未确认，请检查会话后重试');
      _sent = true;
      trace.succeeded();
    } catch (error, stack) {
      trace.failed(error, stack);
      rethrow;
    } finally {
      _sending = false;
    }
  }
}
