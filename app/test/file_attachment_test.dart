import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/attachment_cache.dart';
import 'package:linkx_flutter/core/file_attachment.dart';

final class _PickedFile extends PlatformFile {
  _PickedFile({
    this.name = '项目说明.pdf',
    Uri? uri,
    this.knownBytes,
    required this.stream,
  }) : uri = uri ?? Uri.parse('content://test-provider/selected/42');

  @override
  final String name;
  @override
  final Uri uri;
  final int? knownBytes;
  final Stream<Uint8List> Function() stream;
  var streamReads = 0;

  @override
  int? lengthSync() => knownBytes;
  @override
  Future<int?> length() async => throw StateError('Do not read twice for size');
  @override
  Future<Uint8List> readAsBytes() =>
      throw StateError('Do not buffer the entire document');
  @override
  Never get xFile => throw StateError('Read through the provider abstraction');
  @override
  Stream<Uint8List> readAsByteStream() {
    streamReads++;
    return stream();
  }
}

Matcher _errorContaining(String text) =>
    isA<ApiError>().having((error) => error.message, 'message', contains(text));

void main() {
  late Directory workspace;
  late Directory documents;
  late FileAttachmentPreparer preparer;
  late AttachmentCache cache;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('linkx-file-test-');
    documents = await Directory('${workspace.path}/documents').create();
    preparer = FileAttachmentPreparer.atDocuments('account-a', documents);
    cache = AttachmentCache.atDocuments('account-a', documents);
  });
  tearDown(() async {
    final resolved = await workspace.resolveSymbolicLinks();
    final temporary = await Directory.systemTemp.resolveSymbolicLinks();
    expect(Directory(resolved).parent.path, temporary);
    expect(
      Directory(resolved).uri.pathSegments
          .where((part) => part.isNotEmpty)
          .last,
      startsWith('linkx-file-test-'),
    );
    await Directory(resolved).delete(recursive: true);
  });

  Future<List<FileSystemEntity>> generated() async =>
      (await cache.directory()).list(followLinks: false).toList();

  _PickedFile bytes({String name = '项目说明.pdf', int? knownBytes}) => _PickedFile(
    name: name,
    knownBytes: knownBytes,
    stream: () => Stream.fromIterable([
      Uint8List.fromList([1, 2]),
      Uint8List.fromList([3]),
    ]),
  );

  test(
    'a readable provider with no local path stages a streamed private copy',
    () async {
      final selected = bytes(knownBytes: 3);
      expect(selected.path, isNull);
      final result = await preparer.prepare(selected);
      expect(result.name, '项目说明.pdf');
      expect(result.bytes, 3);
      expect(File(result.path).parent.path, (await cache.directory()).path);
      expect(
        File(result.path).uri.pathSegments.last,
        matches(r'^file-[0-9]+-[a-f0-9]{32}\.pdf$'),
      );
      expect(await File(result.path).readAsBytes(), [1, 2, 3]);
      expect(selected.streamReads, 1);
      expect((await cache.stats()).pendingCount, 1);
      await cache.clear();
      expect(await File(result.path).exists(), isTrue);
      await cache.allowCleanup(result.path);
      expect((await cache.clear()).fileCount, 1);
      expect(await File(result.path).exists(), isFalse);
    },
  );

  test(
    'local original survives copying and abandoning the generated file',
    () async {
      final original = File('${workspace.path}/source.txt');
      await original.writeAsString('original');
      final selected = _PickedFile(
        name: '原始文件.TXT',
        uri: original.uri,
        knownBytes: 8,
        stream: () => original.openRead().map(Uint8List.fromList),
      );
      final result = await preparer.prepare(selected);
      expect(result.name, '原始文件.TXT');
      expect(result.path, endsWith('.txt'));
      expect(await File(result.path).readAsString(), 'original');
      await preparer.discard(result);
      expect(await File(result.path).exists(), isFalse);
      expect(await original.readAsString(), 'original');
    },
  );

  test(
    'names never control destination paths and unsafe extensions use bin',
    () async {
      final suspicious = '../../another-account/密钥.very_long_extension';
      final result = await preparer.prepare(bytes(name: suspicious));
      expect(result.name, suspicious);
      expect(File(result.path).parent.path, (await cache.directory()).path);
      expect(result.path, endsWith('.bin'));
      expect(result.path, isNot(contains('another-account')));
      final unicode = await preparer.prepare(bytes(name: '资料.文档'));
      expect(unicode.path, endsWith('.bin'));
    },
  );

  test('concurrent selection with identical names never overwrites an existing copy', () async {
    final results = await Future.wait([
      preparer.prepare(bytes()),
      preparer.prepare(bytes()),
    ]);
    expect(results[0].path, isNot(results[1].path));
    expect((await cache.stats()).pendingCount, 2);
  });

  test('remote network URIs are rejected before stream access', () async {
    for (final uri in [
      'https://example.invalid/private',
      'http://127.0.0.1/internal',
      'file://remote-server/private',
      'data:text/plain,hello',
    ]) {
      final selected = _PickedFile(
        uri: Uri.parse(uri),
        stream: () => throw StateError('must not read'),
      );
      await expectLater(
        preparer.prepare(selected),
        throwsA(_errorContaining('来源')),
      );
      expect(selected.streamReads, 0);
    }
    expect(await generated(), isEmpty);
  });

  test(
    'known oversize, invalid size and empty file fail before reading',
    () async {
      for (final size in [FileAttachmentPreparer.maxBytes + 1, -1, 0]) {
        final selected = _PickedFile(
          knownBytes: size,
          stream: () => throw StateError('must not read'),
        );
        await expectLater(preparer.prepare(selected), throwsA(isA<ApiError>()));
        expect(selected.streamReads, 0);
      }
      expect(await generated(), isEmpty);
    },
  );

  test('empty or truncated streams remove only the partial copy', () async {
    await expectLater(
      preparer.prepare(_PickedFile(stream: () => const Stream.empty())),
      throwsA(_errorContaining('空文件')),
    );
    await expectLater(
      preparer.prepare(bytes(knownBytes: 4)),
      throwsA(_errorContaining('不完整')),
    );
    await expectLater(
      preparer.prepare(bytes(knownBytes: 2)),
      throwsA(_errorContaining('不一致')),
    );
    expect(await generated(), isEmpty);
  });

  test(
    'unknown size is counted while streaming and stops beyond 90 MiB',
    () async {
      final block = Uint8List(1024 * 1024);
      var chunks = 0;
      final selected = _PickedFile(
        stream: () async* {
          for (var index = 0; index < 100; index++) {
            chunks++;
            yield block;
          }
        },
      );
      await expectLater(
        preparer.prepare(selected),
        throwsA(_errorContaining('90 MB')),
      );
      expect(chunks, 91);
      expect(await generated(), isEmpty);
    },
  );

  test(
    'unreadable providers expose a Chinese error without sensitive details',
    () async {
      final selected = _PickedFile(
        stream: () async* {
          yield Uint8List.fromList([1]);
          throw const FileSystemException('secret/raw-provider-path');
        },
      );
      await expectLater(
        preparer.prepare(selected),
        throwsA(
          isA<ApiError>()
              .having(
                (error) => error.message,
                'Chinese feedback',
                contains('无法读取'),
              )
              .having(
                (error) => error.message,
                'no provider internals',
                isNot(contains('secret')),
              ),
        ),
      );
      expect(await generated(), isEmpty);
    },
  );

  test(
    'cancelled selection is not read and cancellation during read removes copy',
    () async {
      var cancelled = true;
      final selected = bytes();
      await expectLater(
        preparer.prepare(selected, isCancelled: () => cancelled),
        throwsA(_errorContaining('取消')),
      );
      expect(selected.streamReads, 0);
      cancelled = false;
      final duringRead = _PickedFile(
        stream: () async* {
          yield Uint8List.fromList([1]);
          cancelled = true;
          yield Uint8List.fromList([2]);
        },
      );
      await expectLater(
        preparer.prepare(duringRead, isCancelled: () => cancelled),
        throwsA(_errorContaining('取消')),
      );
      expect(await generated(), isEmpty);
    },
  );

  test('stalled provider times out and closes its subscription', () async {
    var closed = false;
    final source = StreamController<Uint8List>(
      onCancel: () {
        closed = true;
      },
    );
    final limited = FileAttachmentPreparer.atDocuments(
      'account-a',
      documents,
      readTimeout: const Duration(milliseconds: 30),
    );
    await expectLater(
      limited.prepare(_PickedFile(stream: () => source.stream)),
      throwsA(_errorContaining('超时')),
    );
    expect(closed, isTrue);
    expect(await generated(), isEmpty);
    await source.close();
  });

  test(
    'continuous progress still respects total preparation deadline',
    () async {
      final limited = FileAttachmentPreparer.atDocuments(
        'account-a',
        documents,
        readTimeout: const Duration(seconds: 1),
        totalTimeout: const Duration(milliseconds: 80),
      );
      final selected = _PickedFile(
        stream: () async* {
          for (var index = 0; index < 100; index++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            yield Uint8List.fromList([index]);
          }
        },
      );
      await expectLater(
        limited.prepare(selected),
        throwsA(_errorContaining('超时')),
      );
      expect(await generated(), isEmpty);
    },
  );

  test('discard cannot remove a foreign account copy or an original', () async {
    final other = FileAttachmentPreparer.atDocuments('account-b', documents);
    final foreign = await other.prepare(bytes());
    await preparer.discard(foreign);
    expect(await File(foreign.path).exists(), isTrue);
    final original = File('${workspace.path}/file-1-${'a' * 32}.pdf');
    await original.writeAsString('original');
    await preparer.discard(
      PreparedFileAttachment(
        path: original.path,
        name: 'original.pdf',
        bytes: 8,
      ),
    );
    expect(await original.readAsString(), 'original');
  });
}
