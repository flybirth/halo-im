import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import 'api_error.dart';
import 'file_attachment.dart';

/// Picker paths are temporary, untrusted inputs. Check the actual readable
/// file, not an extension or the provider's claimed size, before invoking IM.
Future<void> validatePickedMedia(XFile picked, {required String label}) async {
  try {
    final file = File(picked.path);
    if (picked.path.trim().isEmpty || !file.isAbsolute) {
      throw ApiError('无法读取$label，请保存到手机后重新选择');
    }
    final stat = await file.stat().timeout(const Duration(seconds: 10));
    if (stat.type != FileSystemEntityType.file) {
      throw ApiError('$label已失效，请重新选择');
    }
    if (stat.size == 0) throw ApiError('$label内容为空，请重新选择');
    if (stat.size > FileAttachmentPreparer.maxBytes) {
      throw ApiError('$label不能超过 90 MB');
    }
    // Avoid loading a potentially 90 MiB selection into Dart memory.
    final first = await file
        .openRead(0, 1)
        .first
        .timeout(const Duration(seconds: 10));
    if (first.isEmpty) throw ApiError('$label内容为空，请重新选择');
  } on ApiError {
    rethrow;
  } on TimeoutException {
    throw ApiError('读取$label超时，请下载到手机后重新选择');
  } catch (_) {
    throw ApiError('无法读取$label，请下载到手机后重新选择');
  }
}

/// Timing out a MethodChannel future does not cancel native video decoding.
/// A late native success still owns a generated thumbnail, so release only
/// that returned copy instead of abandoning it as a permanent pending file.
Future<String?> waitForVideoThumbnail(
  Future<String?> operation, {
  required Future<void> Function(String path) discard,
  Duration timeout = const Duration(seconds: 20),
}) async {
  var abandoned = false;
  final observed = operation.then((path) async {
    if (abandoned && path != null && path.isNotEmpty) {
      try {
        await discard(path);
      } catch (_) {
        // Cleanup remains scoped to the original account's generated cache.
        // A late cleanup failure must not crash the newly displayed page.
      }
      return null;
    }
    return path;
  });
  try {
    return await observed.timeout(timeout);
  } on TimeoutException {
    abandoned = true;
    rethrow;
  }
}

/// Android can recreate the process while its external picker is open. The
/// native recovery cache does NOT identify the originating account/chat, so
/// recovered files must never be automatically sent to whichever chat opens.
class InterruptedMediaSelection {
  InterruptedMediaSelection({
    bool? android,
    Future<LostDataResponse> Function()? retrieve,
  }) : _android = android ?? (!kIsWeb && Platform.isAndroid),
       _retrieve = retrieve ?? ImagePicker().retrieveLostData;

  static final instance = InterruptedMediaSelection();
  final bool _android;
  final Future<LostDataResponse> Function() _retrieve;
  Future<String?>? _notice;

  /// One native consumption per process. Account switches cannot turn stale
  /// native paths into a new account's attachment.
  Future<String?> takeNotice() {
    if (!_android || _notice != null) return Future.value();
    return _notice = _read();
  }

  Future<String?> _read() async {
    try {
      final result = await _retrieve().timeout(const Duration(seconds: 5));
      if (result.isEmpty) return null;
      return '上次选择的照片或视频被系统中断，请重新选择后发送';
    } catch (_) {
      // Old OS/plugin builds may not expose recovery. Never block chat startup
      // or invent a recovered attachment if that query fails.
      return null;
    }
  }
}
