import 'dart:convert';

import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../core/business_api.dart';

Json customData(Message message) {
  try {
    final raw = message.customElem?.data;
    if (raw == null || raw.length > 65536) return {};
    final data = jsonDecode(raw);
    return data is Map ? Map<String, dynamic>.from(data) : {};
  } catch (_) {
    return {};
  }
}

String customKind(Json data) {
  final protocol = '${data['protocol'] ?? ''}',
      type = '${data['customType'] ?? ''}';
  if (data['type'] == 'ordinary_red_packet') return 'packet';
  if (protocol == 'linkx.sticker.v1' && type == '210') return 'sticker';
  if (protocol == 'linkx.meeting.invite.v1' && type == '220') return 'meeting';
  if (protocol == 'linkx.live.invite.v1' && type == '230') return 'live';
  if (type == '200' && ['c100', 'c101'].contains(data['callType'])) {
    return 'call';
  }
  return '';
}

class CallRecordText {
  const CallRecordText(this.title, this.detail);
  final String title, detail;

  /// One line for the conversation list. The chat card shows the two parts.
  String get line => '$title · $detail';
}

CallRecordText callRecordText(Map<dynamic, dynamic> data) {
  final raw = data['duration'];
  final parsed = raw is num && raw.isFinite
      ? raw.toInt()
      : int.tryParse('$raw') ?? 0;
  final duration = parsed < 0 ? 0 : (parsed > 86400 ? 86400 : parsed);
  final title = data['callType'] == 'c100' ? '视频通话' : '语音通话';
  final detail = duration > 0
      ? '通话时长 ${duration ~/ 60}:${(duration % 60).toString().padLeft(2, '0')}'
      : const {
              'reject': '已拒绝',
              'cancel': '已取消',
              'busy': '忙线',
              'no_reply': '未接听',
              'connection_lost': '网络中断',
            }['${data['result']}'] ??
            '通话已结束';
  return CallRecordText(title, detail);
}

String customMessageSummary(Message message) {
  final data = customData(message);
  if (customKind(data) == 'packet') return '[USDT红包]';
  if (customKind(data) == 'call') return callRecordText(data).line;
  final description = message.customElem?.description?.trim() ?? '';
  return description.isEmpty ? '[自定义消息]' : description;
}

bool isRevokeNotice(Message message) =>
    message.contentType == 111 || message.contentType == 2101;

/// Sentence for a recall. Content type 2101 is what the installed SDK stores.
/// Detail may be MessageRevoked (`revokerID`) or RevokeMsgTips (`revokerUserID`).
String? revokeNoticeText(
  Map data, {
  int? contentType,
  String? selfUserId,
}) {
  final revokerId = '${data['revokerID'] ?? data['revokerUserID'] ?? ''}'
      .trim();
  final nickname = '${data['revokerNickname'] ?? ''}'.trim();
  final sourceId = '${data['sourceMessageSendID'] ?? ''}'.trim();
  final sourceName = '${data['sourceMessageSenderNickname'] ?? ''}'.trim();
  final typed = contentType == 2101 || contentType == 111;
  final shaped =
      revokerId.isNotEmpty ||
      data.containsKey('isAdminRevoke') ||
      data.containsKey('sesstionType');
  if (!typed && !shaped) return null;
  if (!typed && data['opUser'] is Map && revokerId.isEmpty) return null;
  final admin =
      data['isAdminRevoke'] == true ||
      (revokerId.isNotEmpty && sourceId.isNotEmpty && revokerId != sourceId);
  final mine =
      selfUserId != null && selfUserId.isNotEmpty && revokerId == selfUserId;
  if (admin) {
    final operator = mine
        ? '你'
        : (nickname.isNotEmpty ? nickname : '群管理员');
    return sourceName.isEmpty
        ? '$operator撤回了一条群消息'
        : '$operator撤回了 $sourceName 的一条消息';
  }
  if (mine) return '你撤回了一条消息';
  if (nickname.isNotEmpty) return '$nickname撤回了一条消息';
  if (sourceName.isNotEmpty && (sourceId.isEmpty || sourceId == revokerId)) {
    return '$sourceName撤回了一条消息';
  }
  return '撤回了一条消息';
}

String notificationText(Message message, {String? selfUserId}) {
  try {
    final raw = message.notificationElem?.detail ?? '{}';
    final decoded = jsonDecode(raw);
    final data = decoded is Map ? decoded : <dynamic, dynamic>{};
    if ('${data['defaultTips'] ?? ''}'.trim().isNotEmpty) {
      return '${data['defaultTips']}'.trim();
    }
    final revoke = revokeNoticeText(
      data,
      contentType: message.contentType,
      selfUserId: selfUserId,
    );
    if (revoke != null) return revoke;
    final actor = '${(data['opUser'] as Map?)?['nickname'] ?? '管理员'}';
    return switch (message.contentType) {
      1501 => '$actor 创建了群聊',
      1502 => '$actor 修改了群信息',
      1504 => '${(data['quitUser'] as Map?)?['nickname'] ?? '成员'} 退出了群聊',
      1507 => '$actor 转让了群主',
      1508 => '$actor 移除了群成员',
      1509 => '$actor 邀请了新成员',
      1510 => '${(data['entrantUser'] as Map?)?['nickname'] ?? '新成员'} 加入了群聊',
      1511 => '$actor 解散了群聊',
      1512 => '$actor 禁言了成员',
      1513 => '$actor 取消了成员禁言',
      1514 => '$actor 开启了全员禁言',
      1515 => '$actor 关闭了全员禁言',
      1519 => '$actor 修改了群公告',
      _ => message.notificationElem?.defaultTips ?? '系统通知',
    };
  } catch (_) {
    if (message.contentType == 2101) return '撤回了一条消息';
    return message.notificationElem?.defaultTips ?? '系统通知';
  }
}
