import 'dart:convert';

import '../core/business_api.dart';
import '../im/social_service.dart';

/// Legacy 1403 notifications and custom-business envelopes. A signal is only a
/// hint to query durable status; it never supplies media credentials/acceptance.
Json? parseCallSignal(dynamic raw) {
  Json? walk(dynamic value, int depth) {
    if (depth > 5) return null;
    if (value is String) {
      if (value.length > 65536) return null;
      try {
        return walk(jsonDecode(value), depth + 1);
      } catch (_) {
        return null;
      }
    }
    if (value is! Map) return null;
    final row = Map<String, dynamic>.from(value);
    final action = intValue(row['action']);
    final roomObject = row['room'] is Map ? row['room'] as Map : const {};
    final room =
        '${roomObject['id'] ?? row['roomID'] ?? row['roomName'] ?? row['callID'] ?? row['callId'] ?? ''}'
            .trim();
    if (action >= 1 && action <= 9 && room.isNotEmpty && room.length <= 160) {
      return {...row, 'action': action, 'roomName': room};
    }
    for (final key in [
      'signalElem',
      'signalingElem',
      'notificationElem',
      'detail',
      'customElem',
      'content',
      'signalInfo',
      'signal',
      'invitation',
      'data',
    ]) {
      final found = walk(row[key], depth + 1);
      if (found != null) return found;
    }
    return null;
  }

  return walk(raw, 0);
}
