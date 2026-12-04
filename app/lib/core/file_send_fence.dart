import 'dart:convert';

/// Local SDK metadata, never message content or a server retry instruction.
/// The native SDK persists this before upload/message dispatch. An interrupted
/// invocation therefore remains uncertain even after the controller restarts.
class FileSendFence {
  static const _key = '_linkx_file_send_fence_v1';

  static Map<String, dynamic>? _envelope(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) return null;
      final marker = decoded[_key];
      if (marker is! Map<String, dynamic> ||
          marker['state'] != 'awaiting_ack' ||
          !marker.containsKey('original') ||
          (marker['original'] != null && marker['original'] is! String)) {
        return null;
      }
      return marker;
    } catch (_) {
      return null;
    }
  }

  static bool contains(String? value) => _envelope(value) != null;

  static String mark(String? original) {
    if (contains(original)) return original!;
    Map<String, dynamic> fields = {};
    try {
      final decoded = jsonDecode(original ?? '');
      if (decoded is Map<String, dynamic>) fields = Map.of(decoded);
    } catch (_) {
      // Non-JSON metadata is preserved verbatim in original.
    }
    return jsonEncode({
      ...fields,
      _key: {'state': 'awaiting_ack', 'original': original},
    });
  }

  static String? restore(String? marked) {
    final envelope = _envelope(marked);
    return envelope == null ? marked : envelope['original'] as String?;
  }
}
