import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/attachment_cache.dart';

void main() {
  late Directory workspace;
  late Directory documents;
  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('linkx-cache-test-');
    documents = await Directory('${workspace.path}/documents').create();
  });
  tearDown(() async {
    final resolved = await workspace.resolveSymbolicLinks();
    final temporary = await Directory.systemTemp.resolveSymbolicLinks();
    // Explicitly verify our generated test directory before recursive teardown.
    expect(Directory(resolved).parent.path, temporary);
    expect(
      Directory(resolved).uri.pathSegments
          .where((part) => part.isNotEmpty)
          .last,
      startsWith('linkx-cache-test-'),
    );
    await Directory(resolved).delete(recursive: true);
  });

  test('clears only acknowledged generated files; preserves retry source and database', () async {
    final cache = AttachmentCache.atDocuments('account-a', documents);
    final directory = await cache.directory();
    final uploaded = File('${directory.path}/voice-123.m4a');
    final pending = File('${directory.path}/voice-456.m4a');
    final foreign = File('${directory.path}/my-original.jpg');
    final database = File('${documents.path}/openim/history.db');
    await database.parent.create();
    await database.writeAsString('messages');
    await uploaded.writeAsBytes([1, 2, 3]);
    await pending.writeAsBytes([4, 5]);
    await foreign.writeAsString('original');
    await cache.allowCleanup(uploaded.path);
    final before = await cache.stats();
    expect(before.fileCount, 1);
    expect(before.totalBytes, 3);
    expect(before.pendingCount, 1);
    final removed = await cache.clear();
    expect(removed.fileCount, 1);
    expect(removed.totalBytes, 3);
    expect(await uploaded.exists(), false);
    expect(await pending.exists(), true);
    expect(await foreign.readAsString(), 'original');
    expect(await database.readAsString(), 'messages');
    expect((await cache.stats()).pendingCount, 1);
  });

  test('explicit logout cleanup removes own pending copies but never other account', () async {
    final first = AttachmentCache.atDocuments('first', documents);
    final second = AttachmentCache.atDocuments('second', documents);
    final a = File('${(await first.directory()).path}/video-a-b-c.jpg');
    final b = File('${(await second.directory()).path}/video-a-b-c.jpg');
    await a.writeAsBytes([1]);
    await b.writeAsBytes([2]);
    expect((await first.clear(includePending: true)).fileCount, 1);
    expect(await a.exists(), false);
    expect(await b.readAsBytes(), [2]);
  });

  test(
    'outside original paths and traversal-like user ids cannot escape scope',
    () async {
      final cache = AttachmentCache.atDocuments('../../downloads', documents);
      final scope = await cache.directory();
      expect(
        scope.parent.path,
        await Directory('${documents.path}/${AttachmentCache.rootName}')
            .resolveSymbolicLinks(),
      );
      final external = File('${workspace.path}/voice-123.m4a');
      await external.writeAsString('public original');
      await cache.allowCleanup(external.path);
      expect((await cache.stats()).fileCount, 0);
      expect((await cache.clear(includePending: true)).fileCount, 0);
      expect(await external.readAsString(), 'public original');
    },
  );

  test('disk root is rejected before enumeration or mutation', () async {
    final diskRoot = Platform.isWindows
        ? '${Directory.current.absolute.path.substring(0, 2)}\\'
        : '/';
    final cache = AttachmentCache.atDocuments('account', Directory(diskRoot));
    await expectLater(cache.stats(), throwsA(isA<ApiError>()));
    await expectLater(
      cache.clear(includePending: true),
      throwsA(isA<ApiError>()),
    );
  });

  test(
    'unknown directories are not traversed or removed even below owned scope',
    () async {
      final cache = AttachmentCache.atDocuments('account', documents);
      final scope = await cache.directory();
      final nested = File('${scope.path}/nested/voice-123.m4a');
      await nested.parent.create();
      await nested.writeAsString('not registered');
      await cache.allowCleanup(nested.path);
      await cache.clear(includePending: true);
      expect(await nested.readAsString(), 'not registered');
    },
  );

  test(
    'linked cache root is rejected without touching its destination',
    () async {
      final external = await Directory('${workspace.path}/originals').create();
      final original = File('${external.path}/voice-123.m4a');
      await original.writeAsString('original');
      final link = Link('${documents.path}/${AttachmentCache.rootName}');
      try {
        await link.create(external.path);
      } on FileSystemException {
        markTestSkipped(
          'OS does not allow creating a symbolic link in this test environment',
        );
        return;
      }
      final cache = AttachmentCache.atDocuments('account', documents);
      await expectLater(
        cache.clear(includePending: true),
        throwsA(isA<ApiError>()),
      );
      expect(await original.readAsString(), 'original');
      await link.delete();
    },
  );

  test(
    'empty account does not create or clear an anonymous shared scope',
    () async {
      final cache = AttachmentCache.atDocuments('', documents);
      await expectLater(cache.directory(), throwsA(isA<ApiError>()));
      expect(
        await Directory(
          '${documents.path}/${AttachmentCache.rootName}/anonymous',
        ).exists(),
        false,
      );
    },
  );

  test(
    'discard accepts only exact generated leaves and cleans its release marker',
    () async {
      final cache = AttachmentCache.atDocuments('account', documents);
      final directory = await cache.directory();
      final valid = File('${directory.path}/file-123-${'a' * 32}.pdf');
      final unregistered = File('${directory.path}/file-important.pdf');
      await valid.writeAsBytes([1, 2]);
      await unregistered.writeAsString('keep');
      await cache.allowCleanup(valid.path);
      await cache.discardGenerated(unregistered.path);
      expect(await unregistered.readAsString(), 'keep');
      await cache.discardGenerated(valid.path);
      expect(await valid.exists(), isFalse);
      final markers = Directory('${directory.path}/.released');
      expect(await markers.list().toList(), isEmpty);
      await cache.discardGenerated(valid.path);
    },
  );
}
