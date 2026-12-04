import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';

void main() {
  test(
    'unwraps legacy payload and field aliases while retaining recipient',
    () {
      final parsed = parsePush(
        jsonEncode({
          'user_id': 'recipient',
          'payload': jsonEncode({
            'event_type': 'call.invite',
            'conversation_id': 'c',
            'sender_id': 's',
            'expires_at': 1700000000,
          }),
        }),
      );
      expect(parsed['user_id'], 'recipient');
      expect(parsed['conversationID'], 'c');
      expect(parsed['senderID'], 's');
      expect(isCallPush(parsed), true);
    },
  );
  test('expired invites work with seconds and milliseconds', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000001000);
    expect(expiredPush(parsePush({'expires_at': 1700000000}), now), true);
    expect(expiredPush(parsePush({'expiresAt': 1700000000000}), now), true);
    expect(expiredPush(parsePush({'expires_at': 1700000060}), now), false);
  });
  test('message notification ids identify the existing chat', () {
    expect(
      conversationTargetFromId('si_self_peer', 'self')?.sourceId,
      'peer',
    );
    expect(conversationTargetFromId('si_peer_self', 'self')?.sessionType, 1);
    expect(conversationTargetFromId('sg_group-1', 'self')?.sessionType, 3);
    expect(
      conversationTargetFromId('sg_group-1', 'self')?.sourceId,
      'group-1',
    );
    expect(conversationTargetFromId('g_group-2', 'self')?.sessionType, 2);
    expect(conversationTargetFromId('si_self', 'self'), isNull);
  });
  test('malformed and excessive nesting never crash notification route', () {
    expect(parsePush('bad json'), isEmpty);
    expect(parsePush('[1,2]'), isEmpty);
    dynamic nested = {'event': 'call.invite'};
    for (var i = 0; i < 1000; i++) {
      nested = {'payload': nested};
    }
    expect(parsePush(nested), isEmpty);
  });
  test('normal messages are not accepted as incoming calls', () {
    expect(isCallPush(parsePush({'contentType': 101})), false);
    expect(isCallPush(parsePush({'content_type': 1403})), true);
  });
  test('non-string native payload keys are safely rejected', () {
    expect(parsePush({1: 'invalid'}), isEmpty);
    expect(
      parsePush({
        1: 'invalid',
        'payload': {'event': 'call.invite'},
      }),
      isEmpty,
    );
  });
}
