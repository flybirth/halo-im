import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/attachment_cache.dart';
import 'package:linkx_flutter/core/chat_image.dart';

void main() {
  late Directory workspace;
  late Directory documents;
  late AttachmentCache cache;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('linkx-chat-image-');
    documents = await Directory('${workspace.path}/documents').create();
    cache = AttachmentCache.atDocuments('account-a', documents);
  });

  tearDown(() async {
    final resolved = await workspace.resolveSymbolicLinks();
    await Directory(resolved).delete(recursive: true);
  });

  Future<File> source(String name, int size, {List<int>? header}) async {
    final file = File('${workspace.path}/$name');
    final bytes = Uint8List(size);
    if (header != null) {
      bytes.setRange(0, header.length, header);
    }
    await file.writeAsBytes(bytes);
    return file;
  }

  test('a small photo is sent unchanged and is not recompressed', () async {
    var calls = 0;
    final file = await source('small.jpg', 120 * 1024);
    final prepared = await ChatImagePreparer(
      cache: cache,
      compress:
          (
            path, {
            required minWidth,
            required minHeight,
            required quality,
          }) async {
            calls++;
            return Uint8List(1);
          },
    ).prepare(file.path);
    expect(prepared.path, file.path);
    expect(prepared.generated, false);
    expect(calls, 0);
    expect(await file.length(), 120 * 1024);
  });

  test(
    'an animated gif keeps every frame even when the file is large',
    () async {
      var calls = 0;
      final file = await source(
        'motion.gif',
        800 * 1024,
        header: 'GIF89a'.codeUnits,
      );
      final prepared = await ChatImagePreparer(
        cache: cache,
        compress:
            (
              path, {
              required minWidth,
              required minHeight,
              required quality,
            }) async {
              calls++;
              return Uint8List(1);
            },
      ).prepare(file.path);
      expect(prepared.path, file.path);
      expect(prepared.generated, false);
      expect(calls, 0);
    },
  );

  test('a large image becomes a smaller jpeg in this account cache', () async {
    final file = await source('poster.png', 3 * 1024 * 1024);
    final prepared = await ChatImagePreparer(
      cache: cache,
      compress:
          (
            path, {
            required minWidth,
            required minHeight,
            required quality,
          }) async {
            expect(path, file.absolute.path);
            expect(minWidth, ChatImagePreparer.maxEdge);
            expect(minHeight, ChatImagePreparer.maxEdge);
            expect(quality, ChatImagePreparer.quality);
            return Uint8List(180 * 1024);
          },
    ).prepare(file.path);
    expect(prepared.generated, true);
    expect(prepared.path, isNot(file.path));
    final copy = File(prepared.path);
    expect(await copy.length(), 180 * 1024);
    expect(
      copy.uri.pathSegments.last,
      matches(RegExp(r'^file-\d+-[a-f0-9]{32}\.jpg$')),
    );
    await cache.allowCleanup(prepared.path);
    final removed = await cache.clear();
    expect(removed.fileCount, 1);
    expect(await copy.exists(), false);
    expect(await file.exists(), true);
  });

  test(
    'a result that is not smaller keeps the original and leaves no copy',
    () async {
      final file = await source('already.jpg', 500 * 1024);
      final prepared = await ChatImagePreparer(
        cache: cache,
        compress: (
          path, {
          required minWidth,
          required minHeight,
          required quality,
        }) async => Uint8List(600 * 1024),
      ).prepare(file.path);
      expect(prepared.path, file.path);
      expect(prepared.generated, false);
      final directory = await cache.directory();
      final leftovers = await directory.list().toList();
      expect(leftovers, isEmpty);
    },
  );

  test('a compressor failure still sends the original', () async {
    final file = await source('camera.heic', 2 * 1024 * 1024);
    final prepared = await ChatImagePreparer(
      cache: cache,
      compress:
          (
            path, {
            required minWidth,
            required minHeight,
            required quality,
          }) async {
            throw StateError('encoder unavailable');
          },
    ).prepare(file.path);
    expect(prepared.path, file.path);
    expect(prepared.generated, false);
  });
}
