import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/file_send_fence.dart';

void main() {
  for (final original in <String?>[
    null,
    '',
    'opaque legacy metadata',
    '[1, "two"]',
    '{ "existing": { "value": 2 }, "flag": true }',
    '{"_linkx_file_send_fence_v1":{"legacy":true}}',
  ]) {
    test(
      'file fence restores exact original metadata ${original ?? "null"}',
      () {
        final marked = FileSendFence.mark(original);
        expect(FileSendFence.contains(marked), isTrue);
        expect(FileSendFence.mark(marked), marked);
        expect(FileSendFence.restore(marked), original);
      },
    );
  }

  test('existing JSON keys remain readable while fenced', () {
    final marked = jsonDecode(FileSendFence.mark('{"other":{"a":1}}')) as Map;
    expect(marked['other'], {'a': 1});
  });

  test('unknown malformed local metadata does not invent a fence', () {
    for (final value in [
      '{"_linkx_file_send_fence_v1":true}',
      '{"_linkx_file_send_fence_v1":{"state":"awaiting_ack"}}',
      '{"_linkx_file_send_fence_v1":{"state":"awaiting_ack","original":7}}',
      'broken',
    ]) {
      expect(FileSendFence.contains(value), isFalse);
      expect(FileSendFence.restore(value), value);
    }
  });
}
