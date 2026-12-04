import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'api_error.dart';

typedef MediaReader = Future<Stream<List<int>>> Function(Uri uri);

/// Pictures, voice, video and files already shown in a chat. Text history
/// stays in the OpenIM database; this only keeps the media bytes.
class ReceivedMediaCache {
  ReceivedMediaCache.forUser(String userId)
    : this._(userId, getApplicationSupportDirectory, null);
  ReceivedMediaCache.inDirectory(
    String userId,
    Directory directory, {
    MediaReader? reader,
  }) : this._(userId, () async => directory, reader);

  ReceivedMediaCache._(this.userId, this._root, this._reader);
  final String userId;
  final Future<Directory> Function() _root;
  final MediaReader? _reader;
  static const rootName = 'linkx-received-v1';
  static const maxFileBytes = 512 * 1024 * 1024;
  static const maxTotalBytes = 1024 * 1024 * 1024;
  static final _busy = <String, Future<File?>>{};
  static final _storedName = RegExp(r'^[a-f0-9]{64}(?:\.[a-z0-9]{1,8})?$');

  Future<File?> existing(String url) async {
    if (_https(url) == null) return null;
    final root = await _directory(create: false);
    if (root == null) return null;
    final matched = await _match(root, _hash(url));
    if (matched == null || !await matched.exists() || await matched.length() == 0) {
      return null;
    }
    final file = await _withPlayableSuffix(matched, url);
    try {
      await file.setLastModified(DateTime.now());
    } catch (_) {
      // A clock or filesystem that rejects the touch still has the bytes.
    }
    return file;
  }

  Future<File?> store(String url) {
    final key = '$userId\n$url';
    final pending = _busy[key];
    if (pending != null) return pending;
    final created = _store(url);
    _busy[key] = created;
    return created.whenComplete(() {
      if (identical(_busy[key], created)) _busy.remove(key);
    });
  }

  /// Copy a file the sender already has on this phone into the same cache.
  Future<File?> adopt(File source, String key) async {
    final root = await _directory(create: true);
    if (root == null) return null;
    final hash = _hash(key);
    final sourceExt = _extension(source.path);
    final wanted = _extension(key).isNotEmpty ? _extension(key) : sourceExt;
    final current = await _match(root, hash);
    if (current != null &&
        await current.exists() &&
        await current.length() > 0) {
      if (wanted.isNotEmpty && _extension(current.path).isEmpty) {
        final renamed = _named(root, hash, wanted);
        if (renamed != null) {
          if (await renamed.exists()) await renamed.delete();
          await current.rename(renamed.path);
          return renamed;
        }
      }
      return current;
    }
    final target = _named(root, hash, wanted);
    if (target == null) return null;
    final resolved = File(await source.resolveSymbolicLinks());
    if (!await resolved.exists()) return null;
    final part = File('${target.path}.part');
    try {
      final sink = part.openWrite();
      var total = 0;
      await for (final chunk in resolved.openRead()) {
        total += chunk.length;
        if (total > maxFileBytes) {
          await sink.close();
          if (await part.exists()) await part.delete();
          throw const ApiError('文件过大，无法保存');
        }
        sink.add(chunk);
      }
      await sink.close();
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      await _trim();
      return target;
    } catch (error) {
      if (await part.exists()) await part.delete();
      if (error is ApiError) rethrow;
      throw const ApiError('无法保存到手机');
    }
  }

  Future<({int fileCount, int totalBytes})> stats() async {
    final root = await _directory(create: false);
    if (root == null) return (fileCount: 0, totalBytes: 0);
    var count = 0, bytes = 0;
    await for (final entity in root.list(followLinks: false)) {
      final file = _leaf(root, entity.path);
      if (file == null || !await file.exists()) continue;
      count++;
      bytes += await file.length();
    }
    return (fileCount: count, totalBytes: bytes);
  }

  Future<({int fileCount, int totalBytes})> clear() async {
    final before = await stats();
    final root = await _directory(create: false);
    if (root == null) return before;
    await for (final entity in root.list(followLinks: false)) {
      final file = _leaf(root, entity.path);
      if (file == null) continue;
      if (await file.exists()) await file.delete();
    }
    return before;
  }

  Future<File?> _store(String url) async {
    final uri = _https(url);
    if (uri == null) return null;
    final cached = await existing(url);
    if (cached != null) return cached;
    final target = await _fileFor(url, create: true);
    if (target == null) return null;
    final part = File('${target.path}.part');
    final client = _reader == null ? HttpClient() : null;
    try {
      final Stream<List<int>> bytes;
      if (_reader != null) {
        bytes = await _reader!(uri);
      } else {
        final request = await client!.getUrl(uri).timeout(const Duration(seconds: 20));
        request.followRedirects = true;
        request.maxRedirects = 3;
        final response = await request.close().timeout(const Duration(seconds: 20));
        if (response.statusCode != 200 ||
            response.redirects.any((hop) => hop.location.scheme != 'https')) {
          throw const ApiError('媒体下载失败');
        }
        bytes = response;
      }
      final sink = part.openWrite();
      var total = 0;
      await for (final chunk in bytes.timeout(const Duration(minutes: 5))) {
        total += chunk.length;
        if (total > maxFileBytes) {
          await sink.close();
          throw const ApiError('文件过大，无法缓存');
        }
        sink.add(chunk);
      }
      await sink.close();
      if (total == 0) throw const ApiError('媒体内容为空');
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      final played = await _withPlayableSuffix(target, url);
      await _trim();
      return played;
    } catch (_) {
      if (await part.exists()) await part.delete();
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  /// iOS will not play or save a file whose name has no media suffix.
  Future<File> _withPlayableSuffix(File target, String url) async {
    if (_extension(target.path).isNotEmpty) return target;
    final head = <int>[];
    await for (final chunk in target.openRead(0, 64)) {
      head.addAll(chunk);
      if (head.length >= 64) break;
    }
    final suffix = sniffedMediaExtension(head);
    if (suffix.isEmpty) return target;
    final renamed = _named(target.parent, _hash(url), suffix);
    if (renamed == null) return target;
    if (await renamed.exists()) await renamed.delete();
    await target.rename(renamed.path);
    return renamed;
  }

  Future<void> _trim() async {
    final root = await _directory(create: false);
    if (root == null) return;
    final files = <File>[];
    var total = 0;
    await for (final entity in root.list(followLinks: false)) {
      final file = _leaf(root, entity.path);
      if (file == null || !await file.exists()) continue;
      files.add(file);
      total += await file.length();
    }
    if (total <= maxTotalBytes) return;
    files.sort(
      (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
    );
    for (final file in files) {
      if (total <= maxTotalBytes) return;
      final size = await file.length();
      await file.delete();
      total -= size;
    }
  }

  Uri? _https(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri;
  }

  String _hash(String key) => sha256.convert(utf8.encode(key)).toString();

  Future<File?> _match(Directory root, String hash) async {
    File? bare;
    File? named;
    await for (final entity in root.list(followLinks: false)) {
      final file = _leaf(root, entity.path);
      if (file == null) continue;
      final name = file.uri.pathSegments.last;
      if (name == hash) {
        bare = file;
      } else if (name.startsWith('$hash.')) {
        named ??= file;
      }
    }
    return named ?? bare;
  }

  File? _named(Directory root, String hash, String extension) {
    final name = '$hash$extension';
    if (!_storedName.hasMatch(name)) return null;
    return File('${root.path}${Platform.pathSeparator}$name');
  }

  Future<File?> _fileFor(String key, {required bool create}) async {
    if (key.isEmpty || key.length > 2048) return null;
    final root = await _directory(create: create);
    if (root == null) return null;
    return _named(root, _hash(key), _extension(key));
  }

  /// Container suffix AVFoundation and Photos accept. Empty when unknown.
  static String sniffedMediaExtension(List<int> head) {
    if (head.length >= 12 &&
        head[4] == 0x66 &&
        head[5] == 0x74 &&
        head[6] == 0x79 &&
        head[7] == 0x70) {
      final brand = String.fromCharCodes(head.sublist(8, 12));
      if (brand.startsWith('M4A') || brand.startsWith('M4B')) return '.m4a';
      return '.mp4';
    }
    if (head.length >= 3 && head[0] == 0xFF && head[1] == 0xD8 && head[2] == 0xFF) {
      return '.jpg';
    }
    if (head.length >= 8 &&
        head[0] == 0x89 &&
        head[1] == 0x50 &&
        head[2] == 0x4E &&
        head[3] == 0x47) {
      return '.png';
    }
    if (head.length >= 6 &&
        head[0] == 0x47 &&
        head[1] == 0x49 &&
        head[2] == 0x46) {
      return '.gif';
    }
    if (head.length >= 12 &&
        String.fromCharCodes(head.take(4)) == 'RIFF' &&
        String.fromCharCodes(head.sublist(8, 12)) == 'WEBP') {
      return '.webp';
    }
    if (head.length >= 12 &&
        String.fromCharCodes(head.take(4)) == 'RIFF' &&
        String.fromCharCodes(head.sublist(8, 12)) == 'WAVE') {
      return '.wav';
    }
    if (head.length >= 3 && String.fromCharCodes(head.take(3)) == 'ID3') {
      return '.mp3';
    }
    return '';
  }

  String _extension(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) return '';
    final raw = path.substring(dot + 1).toLowerCase();
    if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(raw)) return '';
    return '.$raw';
  }

  File? _leaf(Directory root, String path) {
    final file = File(path);
    if (file.parent.path != root.path) return null;
    final name = file.uri.pathSegments.last;
    if (name.endsWith('.part') || !_storedName.hasMatch(name)) return null;
    return file;
  }

  String get _scope {
    final bytes = utf8.encode(userId);
    if (bytes.isEmpty || bytes.length > 128) throw const ApiError('媒体缓存缺少有效账号');
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<Directory?> _directory({required bool create}) async {
    try {
      final scope = _scope;
      final supplied = (await _root()).absolute;
      if (!await supplied.exists()) return null;
      final parent = Directory(await supplied.resolveSymbolicLinks());
      return _child(_child(parent, rootName, create: create), scope, create: create);
    } catch (_) {
      return null;
    }
  }

  Directory? _child(Directory? parent, String name, {required bool create}) {
    if (parent == null) return null;
    if (name.isEmpty || name.contains('..') || name.contains(Platform.pathSeparator)) {
      return null;
    }
    final directory = Directory('${parent.path}${Platform.pathSeparator}$name');
    if (!directory.existsSync()) {
      if (!create) return null;
      directory.createSync();
    }
    final resolved = Directory(directory.resolveSymbolicLinksSync());
    if (resolved.parent.path != parent.path) return null;
    if (resolved.statSync().type != FileSystemEntityType.directory) return null;
    return resolved;
  }
}
