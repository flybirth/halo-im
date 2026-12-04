import 'dart:io';

import 'package:flutter/material.dart';

import '../core/api_error.dart';
import '../core/device_media_save.dart';
import '../core/received_media_cache.dart';

Future<void> saveChatMedia(
  BuildContext context, {
  required String userId,
  required String url,
  String? localPath,
  required String name,
  required String kind,
}) async {
  final cache = ReceivedMediaCache.forUser(userId);
  File? file;
  if (localPath != null && localPath.startsWith('/')) {
    final local = File(localPath);
    if (await local.exists()) {
      file = await cache.adopt(local, url.isEmpty ? 'local:$localPath' : url);
    }
  }
  if (file == null) {
    if (url.isEmpty) throw const ApiError('没有可保存的文件');
    file = await cache.store(url);
  }
  if (file == null) throw const ApiError('暂时无法下载，请检查网络后重试');
  final where = await DeviceMediaSave.save(
    path: file.path,
    name: name,
    kind: kind,
  );
  final message = savedMediaMessage(where);
  if (message.isEmpty || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
