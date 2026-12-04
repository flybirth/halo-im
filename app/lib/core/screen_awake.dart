import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../notifications/shell_push_channel.dart';

/// Keeps the phone screen on while a live or a meeting is still open.
///
/// A minimized window counts too. Leaving both lets the phone sleep on its
/// own timer again. The app going to the background still follows the system.
class ScreenAwake {
  static const _channel = MethodChannel('linkx/screen-awake');
  static int _held = 0;

  static Future<void> acquire() => _change(1);

  static Future<void> release() => _change(-1);

  /// Drop every holder. Used when the account leaves, so a page that closes
  /// afterwards cannot push the count below zero.
  static Future<void> reset() async {
    _held = 0;
    await _push(false);
  }

  @visibleForTesting
  static void debugReset() {
    _held = 0;
  }

  static Future<void> _change(int delta) async {
    if (delta < 0 && _held == 0) return;
    final previous = _held;
    _held += delta;
    if ((_held > 0) == (previous > 0)) return;
    await _push(_held > 0);
  }

  static Future<void> _push(bool on) async {
    try {
      await (kIsWeb ? shellPushChannel() : _channel)?.invokeMethod<void>(
        'keepScreenOn',
        {'on': on},
      );
    } catch (_) {}
  }
}
