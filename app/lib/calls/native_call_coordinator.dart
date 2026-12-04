import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../im/social_service.dart';
import 'call_controller.dart';
import 'call_permissions.dart';

/// A CallKit answer is an explicit user action, but its payload is not room
/// authorization. Reconcile the original authenticated /call/status first.
class NativeCallCoordinator extends ChangeNotifier {
  NativeCallCoordinator({
    required this.calls,
    required this.ready,
    required this.userId,
    this.isMediaBusy,
    MethodChannel? channel,
    bool? ios,
  }) : channel = channel ?? const MethodChannel('linkx/callkit'),
       ios = ios ?? (!kIsWeb && Platform.isIOS);

  final CallController calls;
  final bool Function() ready;
  final String Function() userId;
  final bool Function()? isMediaBusy;
  final MethodChannel channel;
  final bool ios;
  bool ownsRingtone = false;
  String error = '';
  bool get listening => _started;
  bool _started = false, _flushing = false, _again = false;
  int _generation = 0;
  String _mirroredRoom = '',
      _mirrorKey = '',
      _controlsKey = '',
      _endedRoom = '';
  String _nativeControlKey = '';
  Timer? _retry;
  StreamSubscription<CallPermissionUpdate>? _permissions;

  Future<void> start() async {
    if (!ios || !ready()) return;
    if (!_started) {
      _started = true;
      calls.addListener(_changed);
      channel.setMethodCallHandler((call) async {
        if (call.method == 'changed') await flush();
      });
      _retry = Timer.periodic(const Duration(seconds: 2), (_) => flush());
      _permissions ??= callPermissionUpdates.listen((update) {
        if (!_started || !calls.active) return;
        if (update.microphone) {
          unawaited(() async {
            try {
              await channel.invokeMethod<void>('reapply');
            } catch (_) {}
          }());
        }
        if (update.camera && calls.video) {
          calls.camera = true;
          calls.media.camera(true);
          calls.notifyListeners();
        }
      });
    }
    try {
      await channel.invokeMethod<dynamic>('configure', {'user_id': userId()});
      await flush();
    } catch (_) {
      error = '系统通话服务未就绪，请检查 iOS 签名及原生构建';
      notifyListeners();
    }
  }

  void foreground(bool active) {
    if (active) unawaited(flush());
  }

  void _changed() => unawaited(flush());

  Future<void> flush() async {
    if (!ios || !_started || !ready()) return;
    if (_flushing) {
      _again = true;
      return;
    }
    _flushing = true;
    final generation = _generation, owner = userId();
    bool current() =>
        _started && generation == _generation && ready() && owner == userId();
    try {
      do {
        _again = false;
        final status = objectMap(await channel.invokeMethod<dynamic>('status'));
        if (!current()) return;
        final nextRingtone = status['ownsRingtone'] == true;
        if (nextRingtone != ownsRingtone) {
          ownsRingtone = nextRingtone;
          notifyListeners();
        }
        final active = objectMap(status['active']);
        final activeRoom = '${active['roomName'] ?? active['callID'] ?? ''}';
        final controls = objectMap(status['controls']);
        // Native mute/hold is authoritative only for this exact room and owner.
        if (status['owner'] == owner &&
            activeRoom.isNotEmpty &&
            activeRoom == calls.room) {
          final revision = '$activeRoom:${controls['revision']}';
          if (_nativeControlKey != revision) {
            if (calls.held != (controls['held'] == true)) {
              calls.setHeld(controls['held'] == true);
            }
            if (controls['muted'] is bool &&
                calls.muted != (controls['muted'] == true)) {
              calls.setMuted(controls['muted'] == true);
            }
            if (controls['speaker'] is bool) {
              calls.adoptSpeaker(controls['speaker'] == true);
            }
            _nativeControlKey = revision;
          }
          // CallKit reports audioActive only after it owns the session.
          // An in-app call already has TRTC audio; treating a missing
          // session as an interruption mutes both voice and video calls.
          final interrupted = status['interrupted'] == true;
          if (calls.audioInterrupted != interrupted) {
            calls.setAudioInterrupted(interrupted);
          }
        } else if (activeRoom.isEmpty && status['interrupted'] is bool) {
          if (calls.audioInterrupted != (status['interrupted'] == true)) {
            calls.setAudioInterrupted(status['interrupted'] == true);
          }
        }
        final events = status['events'] is List
            ? status['events'] as List
            : const [];
        for (final raw in events) {
          if (!current()) return;
          final event = objectMap(raw),
              payload = objectMap(objectMap(raw)['payload']);
          final id = '${event['id'] ?? ''}',
              action = '${event['action'] ?? ''}';
          final room = '${payload['roomName'] ?? payload['callID'] ?? ''}';
          final createdAt = intValue(event['createdAt']);
          final stale =
              createdAt > 0 &&
              DateTime.now().millisecondsSinceEpoch - createdAt > 300000;
          if (id.isEmpty) continue;
          if (event['owner'] != owner ||
              room.isEmpty ||
              stale ||
              isMediaBusy?.call() == true) {
            await channel.invokeMethod<void>('ack', {'id': id});
            if (room.isNotEmpty) {
              await channel.invokeMethod<void>('end', {'roomName': room});
            }
            continue;
          }
          if (!calls.active || calls.room != room) await calls.synchronize();
          if (!current()) return;
          if (calls.room != room) {
            // Status polling can be in flight during cold login. Retain action
            // until a later tick rather than silently losing a lock-screen answer.
            if (!calls.active &&
                [
                  'accept',
                  'reject',
                  'hangup',
                  'cancel',
                  'reset',
                ].contains(action)) {
              break;
            }
            await channel.invokeMethod<void>('ack', {'id': id});
            continue;
          }
          if (action == 'accept') {
            if (createdAt > 0) {
              calls.noteAnswered(
                DateTime.fromMillisecondsSinceEpoch(createdAt),
              );
            }
            if (calls.phase == CallPhase.ringing) await calls.accept();
            if (calls.phase == CallPhase.ringing) break;
          } else if (['reject', 'hangup', 'cancel', 'reset'].contains(action)) {
            await calls.end(reject: action == 'reject' && calls.incoming);
          } else if (action == 'remote_end' || action == 'timeout') {
            // Lifecycle pushes can arrive late; only backend status may clear
            // a live session. Never turn a delayed timeout into a hangup request.
            await calls.synchronize();
          }
          if (!current()) return;
          await channel.invokeMethod<void>('ack', {'id': id});
        }
        if (!current()) return;
        await _mirror();
        error = '';
      } while (_again && current());
    } catch (_) {
      if (current()) error = '系统通话状态暂未同步，将自动重试';
    } finally {
      _flushing = false;
    }
  }

  Future<void> _mirror() async {
    final room = calls.room;
    final tearDown =
        room.isEmpty ||
        !calls.active ||
        calls.phase == CallPhase.ending ||
        calls.phase == CallPhase.failed;
    if (tearDown) {
      final target = _mirroredRoom.isNotEmpty ? _mirroredRoom : room;
      if (target.isNotEmpty && target != _endedRoom) {
        await channel.invokeMethod<void>('end', {'roomName': target});
        _endedRoom = target;
      }
      _mirroredRoom = '';
      _mirrorKey = '';
      _controlsKey = '';
      return;
    }
    _endedRoom = '';
    final key = '$room:${calls.phase.name}:${calls.mediaProvider}';
    if (key != _mirrorKey) {
      final args = <String, dynamic>{
        'roomName': room,
        'handle': calls.peerId,
        'name': calls.peerName,
        'callType': calls.video ? 'c100' : 'c101',
        'video': calls.video,
      };
      if (calls.incoming && calls.phase == CallPhase.ringing) {
        await channel.invokeMethod<void>('incoming', args);
      } else if (!calls.incoming && _mirroredRoom != room) {
        await channel.invokeMethod<void>('outgoing', args);
      }
      if (calls.phase == CallPhase.connected ||
          calls.phase == CallPhase.reconnecting) {
        await channel.invokeMethod<void>('connected', args);
      }
      await channel.invokeMethod<void>('media', {
        'roomName': room,
        'provider': kIsWeb ? 'web' : calls.mediaProvider,
        'ready':
            calls.phase == CallPhase.connected ||
            calls.phase == CallPhase.reconnecting,
      });
      _mirroredRoom = room;
      _mirrorKey = key;
    }
    final controls = '$room:${calls.muted}:${calls.speaker}:${calls.camera}';
    if (_controlsKey != controls) {
      await channel.invokeMethod<void>('controls', {
        'roomName': room,
        'muted': calls.muted,
        'speaker': calls.speaker,
        'camera': calls.camera,
      });
      _controlsKey = controls;
    }
  }

  Future<void> stop() async {
    ++_generation;
    _retry?.cancel();
    _retry = null;
    unawaited(_permissions?.cancel());
    _permissions = null;
    if (_started) calls.removeListener(_changed);
    _started = false;
    _again = false;
    _mirroredRoom = '';
    _mirrorKey = '';
    _controlsKey = '';
    _endedRoom = '';
    _nativeControlKey = '';
    ownsRingtone = false;
    if (ios) {
      channel.setMethodCallHandler(null);
      try {
        await channel.invokeMethod<void>('stop');
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
