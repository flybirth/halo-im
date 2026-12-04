import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/file_attachment.dart';
import 'package:linkx_flutter/core/media_selection.dart';

void main() {
  late Directory directory;
  setUp(
    () async => directory = await Directory.systemTemp.createTemp(
      'linkx-media-validation-',
    ),
  );
  tearDown(() async => directory.delete(recursive: true));

  Matcher message(String text) =>
      isA<ApiError>().having((e) => e.message, 'message', text);

  test(
    'checks actual non-empty local media without changing the original',
    () async {
      final file = File('${directory.path}/photo.jpg');
      await file.writeAsBytes([1, 2, 3]);
      await validatePickedMedia(XFile(file.path), label: '图片');
      expect(await file.readAsBytes(), [1, 2, 3]);
    },
  );

  test(
    'rejects empty, missing, relative, remote and directory paths clearly',
    () async {
      final empty = File('${directory.path}/empty.mp4');
      await empty.create();
      await expectLater(
        validatePickedMedia(XFile(empty.path), label: '视频'),
        throwsA(message('视频内容为空，请重新选择')),
      );
      await expectLater(
        validatePickedMedia(
          XFile('${directory.path}/missing.mp4'),
          label: '视频',
        ),
        throwsA(message('视频已失效，请重新选择')),
      );
      await expectLater(
        validatePickedMedia(XFile(directory.path), label: '图片'),
        throwsA(message('图片已失效，请重新选择')),
      );
      for (final path in [
        '',
        'relative.jpg',
        'https://example.test/image.jpg',
        'content://provider/video/1',
      ]) {
        await expectLater(
          validatePickedMedia(XFile(path), label: '图片'),
          throwsA(message('无法读取图片，请保存到手机后重新选择')),
        );
      }
    },
  );

  test(
    'exact legacy 90 MiB boundary is allowed and larger files rejected',
    () async {
      final file = File('${directory.path}/video.mp4');
      final handle = await file.open(mode: FileMode.write);
      await handle.truncate(FileAttachmentPreparer.maxBytes);
      await handle.close();
      await validatePickedMedia(XFile(file.path), label: '视频');
      final larger = await file.open(mode: FileMode.append);
      await larger.writeByte(1);
      await larger.close();
      await expectLater(
        validatePickedMedia(XFile(file.path), label: '视频'),
        throwsA(message('视频不能超过 90 MB')),
      );
      expect(await file.length(), FileAttachmentPreparer.maxBytes + 1);
    },
  );

  test('native recovery is Android-only and consumed once even during concurrent checks', () async {
    var calls = 0;
    final completing = Completer<LostDataResponse>();
    final recovery = InterruptedMediaSelection(
      android: true,
      retrieve: () {
        calls++;
        return completing.future;
      },
    );
    final first = recovery.takeNotice();
    expect(await recovery.takeNotice(), isNull);
    completing.complete(
      LostDataResponse(
        files: [XFile('/old-account/original-chat.mp4')],
        type: RetrieveType.video,
      ),
    );
    expect(await first, '上次选择的照片或视频被系统中断，请重新选择后发送');
    expect(await recovery.takeNotice(), isNull);
    expect(calls, 1);
    final ios = InterruptedMediaSelection(
      android: false,
      retrieve: () async {
        calls++;
        return LostDataResponse.empty();
      },
    );
    expect(await ios.takeNotice(), isNull);
    expect(calls, 1);
  });

  test(
    'native recovery failure never blocks startup or invents a file',
    () async {
      final recovery = InterruptedMediaSelection(
        android: true,
        retrieve: () async {
          throw MissingPluginException();
        },
      );
      expect(await recovery.takeNotice(), isNull);
      final failure = InterruptedMediaSelection(
        android: true,
        retrieve: () async =>
            LostDataResponse(exception: PlatformException(code: 'lost')),
      );
      expect(await failure.takeNotice(), contains('重新选择'));
    },
  );

  testWidgets(
    '20-second thumbnail timeout cleans only the late native result',
    (tester) async {
      final native = Completer<String?>();
      final discarded = <String>[];
      final pending = waitForVideoThumbnail(
        native.future,
        discard: (path) async => discarded.add(path),
      );
      final failure = expectLater(pending, throwsA(isA<TimeoutException>()));
      await tester.pump(const Duration(seconds: 20));
      await failure;
      expect(discarded, isEmpty);
      native.complete('/original-account/video-late-generated.jpg');
      await tester.pump();
      expect(discarded, ['/original-account/video-late-generated.jpg']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('on-time thumbnail remains available for queue ownership', (
    tester,
  ) async {
    final native = Completer<String?>();
    final discarded = <String>[];
    final pending = waitForVideoThumbnail(
      native.future,
      discard: (path) async => discarded.add(path),
    );
    native.complete('/original-account/video-ready-generated.jpg');
    expect(await pending, '/original-account/video-ready-generated.jpg');
    expect(discarded, isEmpty);
  });

  testWidgets(
    'late native failure and cleanup failure cannot crash navigation',
    (tester) async {
      final native = Completer<String?>();
      final pending = waitForVideoThumbnail(
        native.future,
        discard: (_) async {},
      );
      final failure = expectLater(pending, throwsA(isA<TimeoutException>()));
      await tester.pump(const Duration(seconds: 20));
      await failure;
      native.completeError(PlatformException(code: 'thumbnail_failed'));
      await tester.pump();
      expect(tester.takeException(), isNull);

      final other = Completer<String?>();
      final pendingCleanup = waitForVideoThumbnail(
        other.future,
        discard: (_) async => throw StateError('fixture cleanup failed'),
      );
      final otherFailure = expectLater(
        pendingCleanup,
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump(const Duration(seconds: 20));
      await otherFailure;
      other.complete('/original-account/video-cleanup-generated.jpg');
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
