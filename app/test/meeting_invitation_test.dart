import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/meetings/meeting_invitation.dart';

void main() {
  final scheduled = {
    'id': 41,
    'meeting_code': '123456789',
    'title': '产品讨论',
    'status': 'scheduled',
    'scheduled_start_at': '2027-01-12 09:30:00',
    'started_at': null,
    'expires_at': '2027-01-12 10:30:00',
  };

  test(
    'complete invitation can be pasted without joining or reading clipboard',
    () {
      final invitation = MeetingInvitation(scheduled);
      expect(invitation.text, contains('产品讨论'));
      expect(invitation.text, contains('2027-01-12 09:30（北京时间 UTC+8）'));
      expect(invitation.text, contains('会议号：123456789'));
      expect(invitation.statusLabel, '待开始');
      expect(invitation.canEnter, true);
      expect(parseMeetingCode(invitation.text), '123456789');
    },
  );

  test('one labelled password line is kept and instructions are not', () {
    expect(parseMeetingPassword('会议号：123456789\n入会密码：room-654'), 'room-654');
    expect(parseMeetingPassword('会议密码：Abc 123'), 'Abc 123');
    expect(parseMeetingPassword(MeetingInvitation(scheduled).text), isNull);
    expect(parseMeetingPassword('会议号：123456，密码：456789'), isNull);
    expect(parseMeetingPassword('入会密码：一\n会议密码：二'), isNull);
    expect(parseMeetingPassword('入会密码：请向邀请人获取'), isNull);
  });

  test('bare and explicitly labelled legacy codes are supported', () {
    for (final input in [
      '123456',
      ' 123 456 ',
      '会议号 123456',
      '会议主题：讨论\r\n会议号: 123 456 789\r\n等待加入',
    ]) {
      expect(
        parseMeetingCode(input),
        input.contains('789') ? '123456789' : '123456',
      );
    }
  });

  test('ambiguous codes, phone numbers and arbitrary URLs are rejected', () {
    for (final input in [
      '',
      '12345',
      '1234567890',
      '电话：123456789',
      'https://unknown.test/meeting/123456789',
      '会议号：123456，密码：456789',
      '会议号：123456\n会议号：789123',
      '会议号：123456\n会议号：123456',
      '会议号：1234567890',
      '会议号：123456x',
      '${'a' * 4096}\n会议号：123456',
    ]) {
      expect(
        parseMeetingCode(input),
        isNull,
        reason: input.substring(0, input.length.clamp(0, 50)),
      );
    }
  });

  test(
    '220 card keeps the appointment and never includes private room fields',
    () {
      final payload = MeetingInvitation({
        ...scheduled,
        'password_hash': 'secret-hash',
        'password': 'private-password',
        'meeting_password': 'private-password',
        'token': 'private-media-token',
        'tencent_credentials': {'userSig': 'private-signature'},
      }).payload;
      expect(payload, {
        'protocol': 'linkx.meeting.invite.v1',
        'customType': 220,
        'meeting_id': '41',
        'meeting_code': '123456789',
        'title': '产品讨论',
        'meeting_type': 'video',
        'status': 'scheduled',
        'scheduled_start_at': '2027-01-12 09:30:00',
        'expires_at': '2027-01-12 10:30:00',
        'started_at': '2027-01-12 09:30:00',
      });
      expect(payload.containsKey('password'), isFalse);
      expect(payload.containsKey('password_hash'), isFalse);
      expect(payload.containsKey('meeting_password'), isFalse);
      expect(payload.containsKey('token'), isFalse);
      expect(payload.containsKey('tencent_credentials'), isFalse);
    },
  );

  test('a sent appointment card shows the time and waits until then', () {
    final now = DateTime.utc(2026, 11, 4, 12, 5);
    final alreadySent = <String, dynamic>{
      'title': '沟通会',
      'meeting_code': '350540569',
      'started_at': '2026-11-04 20:30:00',
    };
    final waiting = meetingInviteCardSubtitle(alreadySent, now: now);
    expect(waiting, contains('预约时间：2026-11-04 20:30（北京时间 UTC+8）'));
    expect(waiting, contains('会议号 350540569'));
    expect(waiting, contains('到预约时间后再加入'));
    expect(waiting.contains('点击加入会议'), isFalse);

    final fresh = meetingInviteCardSubtitle({
      ...alreadySent,
      'status': 'scheduled',
      'scheduled_start_at': '2026-11-04 20:30:00',
    }, now: now);
    expect(fresh, contains('预约时间：2026-11-04 20:30（北京时间 UTC+8）'));
    expect(fresh, contains('到预约时间后再加入'));

    final open = meetingInviteCardSubtitle(
      alreadySent,
      now: DateTime.utc(2026, 11, 4, 12, 30),
    );
    expect(open, contains('点击加入会议'));
    expect(open.contains('到预约时间后再加入'), isFalse);
  });

  test('an in-progress card shows the start time and can be joined', () {
    final text = meetingInviteCardSubtitle({
      'meeting_code': '123456',
      'status': 'active',
      'started_at': '2026-11-04 20:30:00',
    }, now: DateTime.utc(2026, 11, 4, 13));
    expect(text, contains('开始时间：2026-11-04 20:30（北京时间 UTC+8）'));
    expect(text, contains('点击加入会议'));
    expect(text.contains('到预约时间后再加入'), isFalse);
  });

  test('a future appointment blocks a guest and still admits the host', () {
    final info = <String, dynamic>{
      'status': 'scheduled',
      'creator_id': 'host-1',
      'scheduled_start_at': '2026-11-04 20:30:00',
    };
    final now = DateTime.utc(2026, 11, 4, 12, 5);
    expect(
      scheduledMeetingJoinBlock(info, userId: 'guest-2', now: now),
      '会议尚未开始，预约时间：2026-11-04 20:30（北京时间 UTC+8）',
    );
    expect(scheduledMeetingJoinBlock(info, userId: 'host-1', now: now), isNull);
    expect(
      scheduledMeetingJoinBlock(
        info,
        userId: 'guest-2',
        now: DateTime.utc(2026, 11, 4, 12, 30),
      ),
      isNull,
    );
    expect(
      scheduledMeetingJoinBlock(
        {...info, 'status': 'active'},
        userId: 'guest-2',
        now: now,
      ),
      isNull,
    );
  });

  test(
    'unavailable meetings have honest Chinese statuses and cannot be invited',
    () {
      for (final entry in {
        'ended': '已结束',
        'expired': '已过期',
        'cancelled': '已取消',
        'unexpected': '状态待确认',
      }.entries) {
        final invitation = MeetingInvitation({
          ...scheduled,
          'status': entry.key,
        });
        expect(invitation.canEnter, false);
        expect(invitation.statusLabel, entry.value);
      }
      expect(
        MeetingInvitation({...scheduled, 'status': 'active'}).statusLabel,
        '进行中',
      );
      expect(
        MeetingInvitation({...scheduled, 'status': 'created'}).statusLabel,
        '未开始',
      );
    },
  );

  test('missing codes cannot create a plausible but unusable invitation', () {
    final invalid = MeetingInvitation({'title': '测试'});
    expect(invalid.valid, false);
    expect(invalid.canEnter, false);
    expect(() => invalid.text, throwsA(isA<ApiError>()));
    expect(() => invalid.payload, throwsA(isA<ApiError>()));
  });

  test('newlines in titles cannot inject a second meeting code', () {
    final invitation = MeetingInvitation({
      ...scheduled,
      'title': '讨论\n会议号：999999',
    });
    expect(parseMeetingCode(invitation.text), '123456789');
  });

  test('UTC and overseas ISO times match legacy Beijing dates', () {
    const expected = '2027-01-12 09:30（北京时间 UTC+8）';
    for (final time in [
      '2027-01-12 09:30:00',
      '2027-01-12T01:30:00Z',
      '2027-01-12T08:30:00+07:00',
      '2027-01-11T17:30:00-08:00',
    ]) {
      expect(meetingTimeLabel(time), expected);
      expect(parseMeetingDate(time)?.toUtc(), DateTime.utc(2027, 1, 12, 1, 30));
      expect(
        parseMeetingDate(time)?.toLocal().toUtc().toIso8601String(),
        '2027-01-12T01:30:00.000Z',
      );
    }
    expect(parseMeetingDate(null), isNull);
    expect(meetingTimeLabel('invalid'), isEmpty);
  });
}
