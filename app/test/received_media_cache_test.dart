import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/received_media_cache.dart';

void main() {
  test('a downloaded picture is reused and then cleared', () async {
    final root = await Directory.systemTemp.createTemp('linkx-media');
    addTearDown(() => root.delete(recursive: true));
    var reads = 0;
    final cache = ReceivedMediaCache.inDirectory(
      'user-1',
      root,
      reader: (uri) async {
        reads++;
        expect(uri.toString(), 'https://cdn.example/a.jpg');
        return Stream.value([1, 2, 3, 4]);
      },
    );
    expect(await cache.store('http://cdn.example/a.jpg'), isNull);
    final first = await cache.store('https://cdn.example/a.jpg');
    final second = await cache.store('https://cdn.example/a.jpg');
    expect(first?.path, second?.path);
    expect(await first!.readAsBytes(), [1, 2, 3, 4]);
    expect(reads, 1);
    final stats = await cache.stats();
    expect(stats.fileCount, 1);
    expect(stats.totalBytes, 4);
    await cache.clear();
    expect((await cache.stats()).fileCount, 0);
    expect(await cache.existing('https://cdn.example/a.jpg'), isNull);
  });

  test('an extensionless voice download is stored as m4a', () async {
    final root = await Directory.systemTemp.createTemp('linkx-media');
    addTearDown(() => root.delete(recursive: true));
    final cache = ReceivedMediaCache.inDirectory(
      'user-1',
      root,
      reader: (_) async => Stream.value(const [
        0, 0, 0, 28,
        0x66, 0x74, 0x79, 0x70,
        0x4d, 0x34, 0x41, 0x20,
        0, 0, 0, 0,
      ]),
    );
    final file = await cache.store('https://cdn.example/object/voice');
    expect(file?.path, endsWith('.m4a'));
    expect((await cache.existing('https://cdn.example/object/voice'))?.path, file?.path);
  });
}
