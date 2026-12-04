import '../core/api_error.dart';
import '../core/business_api.dart';

/// Only a bare code or an explicitly labelled invitation line is accepted.
/// Never infer a meeting from a phone number, arbitrary URL, or clipboard data.
String? parseMeetingCode(String input) {
  if (input.length > 4096) return null;
  final value = input.trim();
  final bare = value.replaceAll(RegExp(r'[ \t]'), '');
  if (RegExp(r'^\d{6,9}$').hasMatch(bare)) return bare;
  final lines = RegExp(
    r'^\s*会议号[：: \t]+([0-9][0-9 \t]*[0-9])[ \t]*\r?$',
    multiLine: true,
  ).allMatches(value).toList();
  if (lines.length != 1) return null;
  final code = lines.single.group(1)!.replaceAll(RegExp(r'[ \t]'), '');
  return RegExp(r'^\d{6,9}$').hasMatch(code) ? code : null;
}

/// Only one explicit password line is accepted. A phone number, a meeting
/// code, or the "ask the host" sentence must not become the password.
String? parseMeetingPassword(String input) {
  if (input.length > 4096) return null;
  final lines = RegExp(
    r'^\s*(?:入会密码|会议密码)[：:][ \t]*(\S.*?)\s*$',
    multiLine: true,
  ).allMatches(input).toList();
  if (lines.length != 1) return null;
  final password = lines.single.group(1)!.trim();
  if (password.isEmpty || password.length > 64 || password.contains('邀请人')) {
    return null;
  }
  return password;
}

/// Legacy PHP meeting dates use the backend's Asia/Shanghai timezone, but omit
/// its offset. Explicit ISO offsets are respected. Keep invitation times
/// unambiguous when the sender and recipient are in different countries.
DateTime? parseMeetingDate(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return null;
  final hasZone = RegExp(
    r'(Z|[+-]\d{2}:?\d{2})$',
    caseSensitive: false,
  ).hasMatch(text);
  return DateTime.tryParse(
    hasZone ? text : '${text.replaceFirst(' ', 'T')}+08:00',
  );
}

String meetingTimeLabel(Object? value) {
  final date = parseMeetingDate(value)?.toUtc().add(const Duration(hours: 8));
  if (date == null) return '';
  String pad(int number) => number.toString().padLeft(2, '0');
  return '${date.year}-${pad(date.month)}-${pad(date.day)} '
      '${pad(date.hour)}:${pad(date.minute)}（北京时间 UTC+8）';
}

/// Lines under the title of a 220 chat card.
///
/// Cards already sent store the appointment in [started_at] and omit
/// [scheduled_start_at]. A future [started_at] with no status is that
/// appointment. Once the clock reaches it, the card offers to join.
String meetingInviteCardSubtitle(Json data, {DateTime? now}) {
  final status = '${data['status'] ?? ''}';
  final clock = now ?? DateTime.now();
  final scheduled = meetingTimeLabel(data['scheduled_start_at']);
  final startedAt = parseMeetingDate(data['started_at']);
  final started = meetingTimeLabel(data['started_at']);
  String? timeLine;
  var waiting = false;
  if (scheduled.isNotEmpty || status == 'scheduled') {
    final label = scheduled.isNotEmpty ? scheduled : started;
    final start = parseMeetingDate(
      scheduled.isNotEmpty ? data['scheduled_start_at'] : data['started_at'],
    );
    if (label.isNotEmpty) timeLine = '预约时间：$label';
    waiting = start != null && start.isAfter(clock);
  } else if (started.isNotEmpty &&
      status.isEmpty &&
      startedAt != null &&
      startedAt.isAfter(clock)) {
    timeLine = '预约时间：$started';
    waiting = true;
  } else if (started.isNotEmpty) {
    timeLine = '开始时间：$started';
  }
  if (status == 'active' || status == 'created') waiting = false;
  return [
    ?timeLine,
    '会议号 ${data['meeting_code'] ?? ''}',
    waiting ? '到预约时间后再加入' : '点击加入会议',
  ].join('\n');
}

/// Non-null when this user must not open the join page yet.
///
/// The host may enter early. The room clock still starts at the appointment,
/// so a guest is turned away until [scheduled_start_at].
String? scheduledMeetingJoinBlock(
  Json info, {
  required String userId,
  DateTime? now,
}) {
  if ('${info['status'] ?? ''}' != 'scheduled') return null;
  final start = parseMeetingDate(info['scheduled_start_at']);
  final clock = now ?? DateTime.now();
  if (start == null || !start.isAfter(clock)) return null;
  final creator = '${info['creator_id'] ?? ''}'.trim();
  if (creator.isNotEmpty && creator == userId) return null;
  final when = meetingTimeLabel(info['scheduled_start_at']);
  return when.isEmpty ? '会议尚未开始' : '会议尚未开始，预约时间：$when';
}

class MeetingInvitation {
  MeetingInvitation(Json source) : _source = Map.unmodifiable(source);
  final Json _source;

  String get id => '${_source['meeting_id'] ?? _source['id'] ?? ''}';
  String get code => '${_source['meeting_code'] ?? ''}'.trim();
  bool get valid => RegExp(r'^\d{6,9}$').hasMatch(code);
  String get title {
    final value = '${_source['title'] ?? ''}'
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
    return value.isEmpty ? 'Halo 会议' : value;
  }

  String get status => '${_source['status'] ?? ''}';
  bool get canEnter =>
      valid && ['scheduled', 'created', 'active'].contains(status);
  String get statusLabel => switch (status) {
    'scheduled' => '待开始',
    'created' => '未开始',
    'active' => '进行中',
    'ended' => '已结束',
    'expired' => '已过期',
    'cancelled' => '已取消',
    _ => '状态待确认',
  };
  String get timeLabel {
    final scheduled = meetingTimeLabel(_source['scheduled_start_at']);
    if (scheduled.isNotEmpty) return '预约时间：$scheduled';
    final started = meetingTimeLabel(_source['started_at']);
    return started.isEmpty ? '' : '开始时间：$started';
  }

  String get text {
    _validate();
    return [
      '邀请你加入 Halo 会议',
      '会议主题：$title',
      '会议状态：$statusLabel',
      if (timeLabel.isNotEmpty) timeLabel,
      '会议号：$code',
      '打开 Halo → 我的 → 会议中心 → 加入会议，输入以上会议号。',
      '如有会议密码，请向邀请人获取。',
    ].join('\n');
  }

  /// Whitelist the legacy 220 fields plus the appointment. List APIs can
  /// include password hashes and media credentials: never serialize the
  /// entire room object into a message. Older apps ignore the new keys.
  Json get payload {
    _validate();
    return {
      'protocol': 'linkx.meeting.invite.v1',
      'customType': 220,
      'meeting_id': id,
      'meeting_code': code,
      'title': title,
      'meeting_type': 'video',
      'status': status,
      'scheduled_start_at': '${_source['scheduled_start_at'] ?? ''}',
      'expires_at': _source['expires_at'] ?? '',
      'started_at':
          _source['started_at'] ?? _source['scheduled_start_at'] ?? '',
    };
  }

  void _validate() {
    if (!valid) throw const ApiError('会议信息不完整，请返回会议中心刷新');
  }
}
