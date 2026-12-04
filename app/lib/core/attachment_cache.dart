import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'api_error.dart';

class AttachmentCacheStats {
  const AttachmentCacheStats({
    this.fileCount = 0,
    this.totalBytes = 0,
    this.pendingCount = 0,
  });
  final int fileCount, totalBytes, pendingCount;
}

/// Only our generated recording, thumbnail and document copies are eligible.
/// Selected originals, public downloads and OpenIM's database are never roots.
class AttachmentCache {
  AttachmentCache.forUser(this.userId)
    : _documents = getApplicationDocumentsDirectory;
  AttachmentCache.atDocuments(this.userId, Directory documents)
    : _documents = (() async => documents);
  final String userId;
  final Future<Directory> Function() _documents;
  static const rootName = 'linkx-attachments-v1';
  static final _generated = RegExp(
    r'^(?:voice-[0-9]+\.m4a|video-[a-zA-Z0-9-]+\.jpg|file-[0-9]+-[a-f0-9]{32}\.[a-z0-9]{1,12})$',
  );

  String get _scope {
    final bytes = utf8.encode(userId);
    if (bytes.isEmpty || bytes.length > 128) throw const ApiError('附件缓存缺少有效账号');
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<Directory> directory() async => (await _directory(create: true))!;

  Future<Directory?> _directory({required bool create}) async {
    final scope = _scope;
    final supplied = (await _documents()).absolute;
    if (!await supplied.exists()) throw const ApiError('App 本地目录不可用');
    final documents = Directory(await supplied.resolveSymbolicLinks());
    if (_same(documents.path, documents.parent.path)) {
      throw const ApiError('拒绝将磁盘根目录作为附件目录');
    }
    final cache = await _child(documents, rootName, create: create);
    if (cache == null) return null;
    return _child(cache, scope, create: create);
  }

  Future<Directory?> _child(
    Directory parent,
    String name, {
    required bool create,
  }) async {
    final path = '${parent.path}${Platform.pathSeparator}$name';
    var type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      await Directory(path).create();
      type = await FileSystemEntity.type(path, followLinks: false);
    }
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.directory) {
      throw const ApiError('附件目录异常，已停止清理');
    }
    final resolved = Directory(await Directory(path).resolveSymbolicLinks());
    if (!_same(resolved.parent.path, parent.path) ||
        !_same(resolved.path, path)) {
      throw const ApiError('附件目录超出允许范围，已停止清理');
    }
    return resolved;
  }

  static bool _same(String first, String second) => Platform.isWindows
      ? first.replaceAll('/', '\\').toLowerCase() ==
            second.replaceAll('/', '\\').toLowerCase()
      : first == second;

  Future<File?> _file(Directory directory, String path) async {
    final file = File(path).absolute;
    if (!_same(file.parent.path, directory.path) ||
        !_generated.hasMatch(file.uri.pathSegments.last) ||
        await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
      return null;
    }
    final resolved = File(await file.resolveSymbolicLinks());
    if (!_same(resolved.parent.path, directory.path) ||
        !_same(resolved.path, file.path)) {
      return null;
    }
    return resolved;
  }

  /// Successful upload marks only an app-generated copy as redownloadable.
  /// Failed/unfinished recordings remain protected so retry stays possible.
  Future<void> allowCleanup(String path) async {
    try {
      await _allowCleanup(path);
    } catch (_) {
      // Bookkeeping must never turn an acknowledged send into a failed send.
      // An unmarked copy is retained rather than risking an unsafe deletion.
    }
  }

  Future<void> _allowCleanup(String path) async {
    final root = await _directory(create: false);
    if (root == null) return;
    final file = await _file(root, path);
    if (file == null) return;
    final markers = (await _child(root, '.released', create: true))!;
    final marker = File(
      '${markers.path}${Platform.pathSeparator}${file.uri.pathSegments.last}',
    );
    final type = await FileSystemEntity.type(marker.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) await marker.create();
  }

  /// Remove only an explicitly abandoned app-generated leaf in this account.
  /// This does not grant permission to delete a picker source or another user.
  Future<void> discardGenerated(String path) async {
    final root = await _directory(create: false);
    if (root == null) return;
    final file = await _file(root, path);
    if (file == null) return;
    await file.delete();
    final markers = await _child(root, '.released', create: false);
    if (markers == null) return;
    final marker = File(
      '${markers.path}${Platform.pathSeparator}${file.uri.pathSegments.last}',
    );
    if (await FileSystemEntity.type(marker.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final resolved = File(await marker.resolveSymbolicLinks());
    if (_same(resolved.parent.path, markers.path) &&
        _same(resolved.path, marker.path)) {
      await marker.delete();
    }
  }

  Future<AttachmentCacheStats> stats() =>
      _scan(clear: false, includePending: false);
  Future<AttachmentCacheStats> clear({bool includePending = false}) =>
      _scan(clear: true, includePending: includePending);

  Future<AttachmentCacheStats> _scan({
    required bool clear,
    required bool includePending,
  }) async {
    final root = await _directory(create: false);
    if (root == null) return const AttachmentCacheStats();
    final markers = await _child(root, '.released', create: false);
    var count = 0, bytes = 0, pending = 0;
    await for (final entity in root.list(followLinks: false)) {
      final file = await _file(root, entity.path);
      if (file == null) continue;
      final marker = markers == null
          ? null
          : File(
              '${markers.path}${Platform.pathSeparator}${file.uri.pathSegments.last}',
            );
      final released =
          marker != null &&
          await FileSystemEntity.type(marker.path, followLinks: false) ==
              FileSystemEntityType.file;
      if (!released && !includePending) {
        pending++;
        continue;
      }
      final size = await file.length();
      if (clear) {
        // Validate the exact leaf again immediately before deletion. No recursive
        // deletion, parent removal, external path, or symbolic-link traversal.
        final verified = await _file(root, file.path);
        if (verified == null) continue;
        await verified.delete();
        if (released && markers != null) {
          final checked = File(await marker.resolveSymbolicLinks());
          if (_same(checked.parent.path, markers.path) &&
              _same(checked.path, marker.path)) {
            await marker.delete();
          }
        }
      }
      count++;
      bytes += size;
    }
    return AttachmentCacheStats(
      fileCount: count,
      totalBytes: bytes,
      pendingCount: pending,
    );
  }
}

String attachmentCacheSize(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < 1024 * 1024
    ? '${(bytes / 1024).toStringAsFixed(1)} KB'
    : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
