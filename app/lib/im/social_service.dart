import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import 'action_session.dart';
import 'openim_service.dart';

Json objectMap(dynamic value) {
  if (value is! Map) throw const ApiError('服务响应不完整，请重试');
  return Map<String, dynamic>.from(value);
}

int intValue(dynamic value) => value is num && value.isFinite
    ? value.toInt()
    : int.tryParse('$value') ?? 0;
bool enabledValue(dynamic value) => value == true || value == 1 || value == '1';

bool canManageGroupMember(
  int actorRole,
  int targetRole, {
  required bool self,
}) => !self && actorRole >= 60 && targetRole > 0 && targetRole < actorRole;

bool officialService(Json config, String id) {
  final explicit = '${config['customer_service_user_id'] ?? ''}'.trim();
  final legacy = config['customer_service_user_ids'];
  final canonical = explicit.isNotEmpty
      ? explicit
      : legacy is List && legacy.isNotEmpty
      ? '${legacy.first}'.trim()
      : '';
  return canonical.isNotEmpty && id == canonical;
}

class SocialService {
  SocialService(this.app) : _session = ImActionSession(app);
  final AppController app;
  final ImActionSession _session;

  Future<Json> user(String id, {String groupId = ''}) async {
    _session.check();
    // Query business visibility before any SDK profile query, including avatar.
    final info = objectMap(
      await app.api.get('/front/api/user/info', {
        'user_id': id,
        if (groupId.isNotEmpty) 'group_id': groupId,
      }),
    );
    _session.check();
    if (groupId.isNotEmpty && !enabledValue(info['group_profile_visible'])) {
      throw const ApiError('该群不允许查看此成员资料');
    }
    final relations = await app.im.sdk.friendshipManager.checkFriend(
      userIDList: [id],
    );
    _session.check();
    final blacks = await app.im.sdk.friendshipManager.getBlacklist();
    _session.check();
    final relation = relations.where((item) => item.userID == id).firstOrNull;
    if (id != _session.owner &&
        (relation == null || ![0, 1].contains(relation.result))) {
      throw const ApiError('好友关系尚未确认，请刷新后重试');
    }
    var remark = '';
    if (relation?.result == 1) {
      try {
        final friends = await app.im.sdk.friendshipManager.getFriendList();
        _session.check();
        final friend = friends
            .where((item) => item.userID == id || item.friendUserID == id)
            .firstOrNull;
        remark = (friend?.remark ?? '').trim();
      } catch (_) {
        remark = '';
      }
    }
    return {
      ...info,
      'remark': remark,
      'friend': relation?.result == 1,
      'blocked': blacks.any((entry) => entry.userID == id),
      'self': id == _session.owner,
      'official': officialService(app.appConfig, id),
      'group_source': groupId,
    };
  }

  Future<void> changeRelationship(
    String id,
    String action, {
    String groupId = '',
    String reason = '',
  }) async {
    _session.check();
    final info = await user(id, groupId: groupId);
    _session.check();
    if (info['self'] == true || info['official'] == true) {
      throw const ApiError('该账号不支持此操作');
    }
    final manager = app.im.sdk.friendshipManager;
    switch (action) {
      case 'add':
        if (info['blocked'] == true ||
            info['friend'] == true ||
            (groupId.isNotEmpty && !enabledValue(info['can_add_from_group']))) {
          throw const ApiError('当前隐私或好友关系不允许添加');
        }
        final sent = await manager.getFriendApplicationListAsApplicant();
        _session.check();
        if (sent.any(
          (entry) => entry.toUserID == id && entry.handleResult == 0,
        )) {
          throw const ApiError('好友申请正在等待处理');
        }
        await manager.addFriend(userID: id, reason: reason);
      case 'delete':
        if (info['friend'] != true || info['blocked'] == true) {
          throw const ApiError('好友关系已改变，请刷新');
        }
        await manager.deleteFriend(userID: id);
      case 'block':
        await manager.addBlacklist(userID: id);
      case 'unblock':
        await manager.removeBlacklist(userID: id);
      default:
        throw const ApiError('不支持此操作');
    }
    _session.check();
    app.im.socialChanges.add(null);
  }

  Future<int> groupRole(String groupId) async {
    _session.check();
    final self = _session.owner;
    final members = await app.im.sdk.groupManager.getGroupMembersInfo(
      groupID: groupId,
      userIDList: [self],
    );
    _session.check();
    final member = members
        .where((item) => item.groupID == groupId && item.userID == self)
        .firstOrNull;
    if (member == null) {
      throw const ApiError('当前已不在群内，或群权限加载失败');
    }
    return member.roleLevel ?? 0;
  }

  Future<String> ownGroupNickname(String groupId) async {
    _session.check();
    final self = _session.owner;
    final members = await app.im.sdk.groupManager.getGroupMembersInfo(
      groupID: groupId,
      userIDList: [self],
    );
    _session.check();
    final member = members
        .where((item) => item.groupID == groupId && item.userID == self)
        .firstOrNull;
    return (member?.nickname ?? '').trim();
  }

  Future<void> groupAction(String groupId, String action, Json fields) async {
    _session.check();
    final parameters = Map<String, dynamic>.of(fields);
    final role = await groupRole(groupId);
    _session.check();
    final owners = {'set_admin', 'transfer_owner', 'dissolve'};
    if (role < 60 || (owners.contains(action) && role != 100)) {
      throw const ApiError('群管理权限已失效');
    }
    final target = parameters['user_id']?.toString();
    if (target != null) {
      final members = await app.im.sdk.groupManager.getGroupMembersInfo(
        groupID: groupId,
        userIDList: [target],
      );
      _session.check();
      final member = members
          .where((item) => item.groupID == groupId && item.userID == target)
          .firstOrNull;
      if (member == null ||
          !canManageGroupMember(
            role,
            member.roleLevel ?? 0,
            self: target == _session.owner,
          )) {
        throw const ApiError('不能管理该成员');
      }
    }
    const routes = {
      'update_name': '/front/api/group/update_name',
      'announcement': '/front/api/group/announcement',
      'set_join_approval': '/front/api/group/set_join_approval',
      'set_member_friend_add': '/front/api/group/set_member_friend_add',
      'set_admin': '/front/api/group/set_admin',
      'transfer_owner': '/front/api/group/transfer_owner',
      'set_all_mute': '/front/api/group/set_all_mute',
      'set_member_mute': '/front/api/group/set_member_mute',
      'remove_member': '/front/api/group/remove_member',
      'dissolve': '/front/api/group/dissolve',
    };
    final route = routes[action];
    if (route == null) throw const ApiError('不支持此群操作');
    _session.check();
    await app.api.post(route, {...parameters, 'group_id': groupId});
    _session.check();
    if (action == 'dissolve') {
      app.im.recordGroupAccess(groupId, GroupAccessState.dismissed);
    }
    app.im.socialChanges.add(null);
  }

  Future<void> _requireGroupRole(String groupId, {int minimum = 20}) async {
    _session.check();
    final role = await groupRole(groupId);
    _session.check();
    final access = app.im.groupAccess(groupId);
    if (access == GroupAccessState.left ||
        access == GroupAccessState.dismissed ||
        role < 20) {
      throw const ApiError('当前已不在群内，无法继续操作');
    }
    if (role < minimum) throw const ApiError('群管理权限已失效，请刷新后重试');
  }

  Future<void> inviteMembers(
    String groupId,
    Iterable<String> recipients,
  ) async {
    _session.check();
    final ids = recipients.where((id) => id.isNotEmpty).toSet();
    final failed = <String>[];
    var successes = 0;
    for (final id in ids) {
      // Each recipient is an independent existing API write. A prior failure
      // or role lookup must never turn the next write into a new-account action.
      await _requireGroupRole(groupId);
      _session.check();
      try {
        await app.api.post('/front/api/group/add_member', {
          'group_id': groupId,
          'user_id': id,
        });
        _session.check();
        successes++;
      } catch (error) {
        _session.check();
        failed.add(friendlyError(error));
      }
    }
    _session.check();
    if (ids.isNotEmpty) app.im.socialChanges.add(null);
    if (failed.isNotEmpty) {
      throw ApiError('已邀请 $successes 人，${failed.length} 人失败：${failed.first}');
    }
  }

  Future<void> setGroupNickname(String groupId, String nickname) async {
    await _requireGroupRole(groupId);
    _session.check();
    await app.api.post('/front/api/group/set_nickname', {
      'group_id': groupId,
      'nickname': nickname,
    });
    _session.check();
    app.im.socialChanges.add(null);
  }

  Future<void> setGroupAvatar(String groupId, String path) async {
    // Called after the system picker. Its original actor and current role are
    // both rechecked; cancelling the picker never reaches this upload method.
    await _requireGroupRole(groupId, minimum: 60);
    _session.check();
    await app.api.uploadAvatar(path, groupId: groupId);
    _session.check();
    app.im.socialChanges.add(null);
  }

  Future<void> setFriendRemark(
    String id,
    String remark, {
    String groupId = '',
  }) async {
    final info = await user(id, groupId: groupId);
    _session.check();
    if (info['friend'] != true ||
        info['blocked'] == true ||
        info['self'] == true ||
        info['official'] == true) {
      throw const ApiError('当前好友关系不支持修改备注，请刷新后重试');
    }
    await app.api.post('/front/api/user/friend_remark', {
      'friend_user_id': id,
      'remark': remark,
    });
    _session.check();
    app.im.socialChanges.add(null);
  }

  Future<void> setConversationFlag(
    ConversationInfo conversation, {
    bool? pinned,
    bool? muted,
  }) async {
    if ((pinned == null) == (muted == null)) {
      throw ArgumentError('One flag required');
    }
    final owner = app.im.userId, epoch = app.im.sessionEpoch;
    final manager = app.im.sdk.conversationManager;
    final next = ConversationReq(
      isPinned: pinned,
      recvMsgOpt: muted == null
          ? null
          : muted
          ? 2
          : 0,
    );
    final previous = ConversationReq(
      isPinned: pinned == null ? null : conversation.isPinned ?? false,
      recvMsgOpt: muted == null ? null : conversation.recvMsgOpt ?? 0,
    );
    await manager.setConversation(conversation.conversationID, next);
    try {
      await app.api.post(
        pinned != null
            ? '/front/api/chat/set_pinned'
            : '/front/api/chat/set_mute',
        {
          'chat_id': conversation.conversationID,
          'chat_type': (conversation.groupID ?? '').isNotEmpty ? 2 : 1,
          if (pinned != null) 'is_pinned': pinned ? 1 : 0,
          if (muted != null) 'is_muted': muted ? 1 : 0,
        },
      );
    } catch (_) {
      try {
        await manager.setConversation(conversation.conversationID, previous);
      } catch (_) {
        throw const ApiError('设置同步失败且回退未确认，请刷新检查当前状态');
      }
      rethrow;
    }
    if (app.im.userId != owner || app.im.sessionEpoch != epoch) return;
    if (pinned != null) conversation.isPinned = pinned;
    if (muted != null) conversation.recvMsgOpt = muted ? 2 : 0;
    app.im.updateConversationFlags(
      conversation.conversationID,
      pinned: pinned,
      muted: muted,
    );
    await app.im.refreshConversations();
  }
}
