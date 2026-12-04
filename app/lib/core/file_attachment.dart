import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'api_error.dart';
import 'attachment_cache.dart';

class PreparedFileAttachment {
  const PreparedFileAttachment({
    required this.path,
    required this.name,
    required this.bytes,
  });

  final String path;
  final String name;
  final int bytes;
}

/// Takes ownership of a copy, never of the document the user selected.
/// The provider can supply a stream without exposing an ordinary file path.
class FileAttachmentPreparer {
  FileAttachmentPreparer.forUser(
    String userId, {
    this.readTimeout = const Duration(seconds: 30),
    this.totalTimeout = const Duration(minutes: 2),
  }) : _cache = AttachmentCache.forUser(userId);
  FileAttachmentPreparer.atDocuments(
    String userId,
    Directory documents, {
    this.readTimeout = const Duration(seconds: 30),
    this.totalTimeout = const Duration(minutes: 2),
  }) : _cache = AttachmentCache.atDocuments(userId, documents);

  static const maxBytes = 90 * 1024 * 1024;
  final AttachmentCache _cache;
  final Duration readTimeout;
  final Duration totalTimeout;
  static final _random = Random.secure();
  static final _extension = RegExp(r'^[a-zA-Z0-9]{1,12}$');

  Future<PreparedFileAttachment> prepare(
    PlatformFile selected, {
    bool Function()? isCancelled,
  }) async {
    File? owned;
    RandomAccessFile? output;
    StreamIterator<Uint8List>? reader;
    final elapsed = Stopwatch()..start();
    Duration remaining() {
      if (isCancelled?.call() ?? false) {
        throw const ApiError('已取消选择文件');
      }
      final result = totalTimeout - elapsed.elapsed;
      if (result <= Duration.zero) throw TimeoutException('prepare');
      return result;
    }

    Future<T> bounded<T>(Future<T> operation) => operation.timeout(remaining());

    try {
      remaining();
      final uri = selected.uri;
      if ((uri.scheme != 'file' && uri.scheme != 'content') ||
          (uri.scheme == 'file' &&
              uri.host.isNotEmpty &&
              uri.host != 'localhost')) {
        throw const ApiError('无法读取这个文件来源，请先保存到手机文件中再选择');
      }
      final expected = selected.lengthSync();
      if (expected != null) {
        if (expected < 0) throw const ApiError('文件大小无效，请重新选择');
        if (expected == 0) throw const ApiError('这是一个空文件，请选择其他文件');
        if (expected > maxBytes) throw const ApiError('文件不能超过 90 MB');
      }

      final directory = await bounded(_cache.directory());
      remaining();
      final name = selected.name.trim().isEmpty ? '文件' : selected.name;
      final extension = selected.extension;
      final suffix = extension != null && _extension.hasMatch(extension)
          ? extension.toLowerCase()
          : 'bin';
      final random = List.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final filename =
          'file-${DateTime.now().microsecondsSinceEpoch}-$random.$suffix';
      final destination = File(
        '${directory.path}${Platform.pathSeparator}$filename',
      );
      // Exclusive creation ensures an existing file can never be overwritten.
      await destination.create(exclusive: true);
      owned = destination;
      remaining();
      output = await destination.open(mode: FileMode.write);
      remaining();
      var count = 0;
      reader = StreamIterator(selected.readAsByteStream());
      final withoutProgress = Stopwatch()..start();
      while (true) {
        final totalRemaining = remaining();
        final readRemaining = readTimeout - withoutProgress.elapsed;
        if (readRemaining <= Duration.zero) throw TimeoutException('read');
        final timeout = totalRemaining < readRemaining
            ? totalRemaining
            : readRemaining;
        if (!await reader.moveNext().timeout(timeout)) break;
        remaining();
        final chunk = reader.current;
        if (chunk.isEmpty) continue;
        withoutProgress.reset();
        count += chunk.length;
        if (count > maxBytes) throw const ApiError('文件不能超过 90 MB');
        if (expected != null && count > expected) {
          throw const ApiError('文件内容与大小不一致，请重新下载后选择');
        }
        // Await each write to keep backpressure, instead of buffering a whole
        // third-party document (which may be large or still downloading).
        await bounded(output.writeFrom(chunk));
        remaining();
      }
      remaining();
      if (count == 0) throw const ApiError('这是一个空文件，请选择其他文件');
      if (expected != null && count != expected) {
        throw const ApiError('文件内容不完整，请重新下载后选择');
      }
      await bounded(output.flush());
      remaining();
      await output.close();
      output = null;
      if (await bounded(destination.length()) != count) {
        throw const ApiError('文件保存不完整，请检查手机存储空间后重试');
      }
      remaining();
      return PreparedFileAttachment(
        path: destination.path,
        name: name,
        bytes: count,
      );
    } catch (error) {
      try {
        await output?.close();
      } catch (_) {
        // Preserve the original error; cleanup below is scoped to our copy.
      }
      if (owned != null) {
        try {
          await _cache.discardGenerated(owned.path);
        } catch (_) {
          // Never broaden cleanup or touch the original on a cleanup failure.
        }
      }
      if (error is ApiError) rethrow;
      if (error is TimeoutException) {
        throw const ApiError('读取文件超时，请先将文件下载到手机后重试');
      }
      throw const ApiError('无法读取或保存文件，请先将文件下载到手机后重试，并检查存储空间');
    } finally {
      elapsed.stop();
      try {
        await reader?.cancel().timeout(const Duration(seconds: 1));
      } catch (_) {
        // A provider unable to close must not leave this screen waiting.
      }
    }
  }

  Future<void> discard(PreparedFileAttachment attachment) =>
      _cache.discardGenerated(attachment.path);
}
