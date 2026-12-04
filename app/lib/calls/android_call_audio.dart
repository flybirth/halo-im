import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'call_controller.dart';

class AndroidCallAudio {
  AndroidCallAudio(this.calls, {MethodChannel? channel, bool? android})
    : channel = channel ?? const MethodChannel('linkx/call_audio'),
      enabled = android ?? Platform.isAndroid;
  final CallController calls;
  final MethodChannel channel;
  final bool enabled;
  bool _started = false, _ringing = false, _ringback = false;

  void start() {
    if (!enabled || _started) return;
    _started = true;
    channel.setMethodCallHandler((event) async {
      // Removing a headset must not leak the remote person's voice on speaker.
      if (event.method == 'headset_disconnected' &&
          calls.active &&
          calls.speaker) {
        calls.toggleSpeaker();
      }
    });
    calls.addListener(_changed);
    _changed();
  }

  void _changed() {
    final next = calls.incoming && calls.phase == CallPhase.ringing;
    if (next != _ringing) {
      _ringing = next;
      unawaited(_send('ring', next));
    }
    final ringback = !calls.incoming && calls.phase == CallPhase.calling;
    if (ringback == _ringback) return;
    _ringback = ringback;
    unawaited(_send('ringback', ringback));
  }

  Future<void> _send(String method, [dynamic argument]) async {
    try {
      await channel.invokeMethod<void>(method, argument);
    } on PlatformException catch (_) {
      // A ringtone failure must not block accepting or ending the call.
    } on MissingPluginException catch (_) {}
  }

  Future<void> stop() async {
    if (!enabled || !_started) return;
    _started = false;
    _ringing = false;
    _ringback = false;
    calls.removeListener(_changed);
    channel.setMethodCallHandler(null);
    await _send('stop');
  }
}
