import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/api_error.dart';

class CallPermissionUpdate {
  const CallPermissionUpdate({required this.microphone, required this.camera});
  final bool microphone;
  final bool camera;
}

final _updates = StreamController<CallPermissionUpdate>.broadcast();

/// Fires when a prompt that outlived the call setup is later allowed.
Stream<CallPermissionUpdate> get callPermissionUpdates => _updates.stream;

Future<bool> _granted(Permission permission) async {
  final status = await permission.status;
  return status.isGranted || status.isLimited;
}

Future<void> _publish() async {
  if (_updates.isClosed) return;
  final microphone = await _granted(Permission.microphone);
  final camera = await _granted(Permission.camera);
  if (!microphone && !camera) return;
  _updates.add(CallPermissionUpdate(microphone: microphone, camera: camera));
}

enum _Permit { granted, denied, pending }

/// A finished denial stops the call. A sheet that is still open does not:
/// answering from the lock screen cannot complete it in a few seconds, and
/// treating that wait as a refusal drops the call before it connects.
Future<_Permit> _ask(Permission permission) async {
  final current = await permission.status;
  if (current.isGranted || current.isLimited) return _Permit.granted;
  if (current.isPermanentlyDenied || current.isRestricted) {
    return _Permit.denied;
  }
  final future = permission.request();
  try {
    final next = await future.timeout(const Duration(milliseconds: 800));
    if (next.isGranted || next.isLimited) {
      unawaited(_publish());
      return _Permit.granted;
    }
    return _Permit.denied;
  } on TimeoutException {
    unawaited(
      future.then((next) {
        if (next.isGranted || next.isLimited) unawaited(_publish());
      }),
    );
    if (await _granted(permission)) return _Permit.granted;
    return _Permit.pending;
  }
}

Future<void> _cameraAfterMicrophone() async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    final status = await Permission.microphone.status;
    if (status.isGranted || status.isLimited) break;
    if (status.isPermanentlyDenied || status.isRestricted) return;
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  if (!await _granted(Permission.microphone)) return;
  await _ask(Permission.camera);
}

Future<void> requestCallPermissions(
  bool video, {
  bool microphone = true,
}) async {
  // In a browser the RTC track request owns the permission prompt.
  if (kIsWeb) return;
  if (microphone) {
    final mic = await _ask(Permission.microphone);
    if (mic == _Permit.denied) {
      throw const ApiError('请在系统设置中允许麦克风权限后重试');
    }
    if (!video) return;
    if (mic == _Permit.pending) {
      unawaited(_cameraAfterMicrophone());
      return;
    }
  }
  if (!video) return;
  final cam = await _ask(Permission.camera);
  if (cam == _Permit.denied) {
    throw const ApiError('请在系统设置中允许摄像头权限后重试');
  }
}
