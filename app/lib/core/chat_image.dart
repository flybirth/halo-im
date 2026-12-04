import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';

import 'attachment_cache.dart';

typedef ChatImageCompressor = Future<Uint8List?> Function(
  String path, {
  required int minWidth,
  required int minHeight,
  required int quality,
});

class PreparedChatImage {
  const PreparedChatImage({required this.path, required this.generated});

  final String path;
  final bool generated;
}

/// Chat photos are uploaded whole, one part at a time, to object storage.
/// A multi-megabyte PNG spends minutes on that link. Screen-sized JPEG is
/// what a phone bubble can show. Files already small enough to send quickly,
/// and animated GIFs, stay untouched.
class ChatImagePreparer {
  ChatImagePreparer({required this.cache, ChatImageCompressor? compress})
    : _compress = compress ?? compressChatImage;

  static const passThroughBytes = 400 * 1024;
  static const maxEdge = 1920;
  static const quality = 84;
  static const compressTimeout = Duration(seconds: 20);

  final AttachmentCache cache;
  final ChatImageCompressor _compress;
  static final _random = Random.secure();

  Future<PreparedChatImage> prepare(String sourcePath) async {
    final source = File(sourcePath);
    final original = PreparedChatImage(path: sourcePath, generated: false);
    try {
      final length = await source.length().timeout(const Duration(seconds: 10));
      if (length <= 0 || length <= passThroughBytes) return original;
      if (await _animatedGif(source)) return original;
      final bytes = await _compress(
        source.absolute.path,
        minWidth: maxEdge,
        minHeight: maxEdge,
        quality: quality,
      ).timeout(compressTimeout);
      if (bytes == null || bytes.isEmpty || bytes.length >= length) {
        return original;
      }
      final directory = await cache.directory();
      final name =
          'file-${DateTime.now().microsecondsSinceEpoch}-${_hex(16)}.jpg';
      final destination = File(
        '${directory.path}${Platform.pathSeparator}$name',
      );
      await destination.create(exclusive: true);
      try {
        await destination.writeAsBytes(bytes, flush: true);
        if (await destination.length() >= length) {
          throw const FormatException('compressed image is not smaller');
        }
      } catch (_) {
        await cache.discardGenerated(destination.path);
        return original;
      }
      return PreparedChatImage(path: destination.path, generated: true);
    } catch (_) {
      return original;
    }
  }

  static String _hex(int bytes) => List.generate(
    bytes,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static Future<bool> _animatedGif(File file) async {
    final header = await file
        .openRead(0, 6)
        .fold<List<int>>(<int>[], (previous, chunk) => previous..addAll(chunk))
        .timeout(const Duration(seconds: 10));
    if (header.length < 6) return false;
    final magic = String.fromCharCodes(header);
    return magic == 'GIF87a' || magic == 'GIF89a';
  }
}

Future<Uint8List?> compressChatImage(
  String path, {
  required int minWidth,
  required int minHeight,
  required int quality,
}) {
  return FlutterImageCompress.compressWithFile(
    path,
    minWidth: minWidth,
    minHeight: minHeight,
    quality: quality,
    format: CompressFormat.jpeg,
    keepExif: false,
    autoCorrectionAngle: true,
  );
}
