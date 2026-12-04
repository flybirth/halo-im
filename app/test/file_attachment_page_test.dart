import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/file_attachment.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/file_attachment_page.dart';

final class _PickedFile extends PlatformFile {
  _PickedFile(this.name);
  @override
  final String name;
  @override
  Uri get uri => Uri.parse('content://documents/$name');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const prepared = PreparedFileAttachment(
  path: '/private/test-account/document.pdf',
  name: '会议资料.pdf',
  bytes: 2048,
);

Future<PreparedFileAttachment> _prepare(
  PlatformFile file, {
  bool Function()? isCancelled,
}) async => prepared;

Future<void> _open(
  WidgetTester tester, {
  required AttachmentPicker picker,
  AttachmentPrepare prepare = _prepare,
  AttachmentDiscard? discard,
  Future<void> Function(PreparedFileAttachment)? onSend,
  AttachmentSend? onSendWithQueue,
  Duration timeout = const Duration(minutes: 2),
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: LinkxTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => FileAttachmentPage(
                  userId: 'fake-test-account',
                  picker: picker,
                  prepare: prepare,
                  discard: discard ?? (_) async {},
                  onSend:
                      onSendWithQueue ??
                      (file, {onQueued}) async {
                        await onSend?.call(file);
                      },
                  pickerTimeout: timeout,
                ),
              ),
            ),
            child: const Text('打开文件'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开文件'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _pressSend(WidgetTester tester) async {
  final button = find.widgetWithText(FilledButton, '发送文件');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
}

void main() {
  setUpAll(() async {
    for (final font in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Geist Sans': 'assets/fonts/Geist.ttf',
      'Noto Sans SC': 'assets/fonts/NotoSansSC.ttf',
      'Chakra Petch': 'assets/fonts/ChakraPetch-Medium.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  testWidgets('opens picker once and cancel is a quiet, reusable state', (
    tester,
  ) async {
    var picks = 0;
    var sends = 0;
    await _open(
      tester,
      picker: () async {
        picks++;
        return null;
      },
      onSend: (_) async => sends++,
    );
    await tester.pumpAndSettle();
    expect(picks, 1);
    expect(find.text('选择要发送的文件'), findsOneWidget);
    expect(find.text('单个文件最大 90 MB'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('失败'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '选择文件'));
    await tester.pumpAndSettle();
    expect(picks, 2);
    expect(sends, 0);
  });

  testWidgets('content provider with no local path is prepared, not ignored', (
    tester,
  ) async {
    var prepares = 0;
    var sends = 0;
    final selected = _PickedFile('provider.pdf');
    expect(selected.path, isNull);
    await _open(
      tester,
      picker: () async => selected,
      prepare: (file, {isCancelled}) async {
        expect(identical(file, selected), isTrue);
        expect(isCancelled!(), isFalse);
        prepares++;
        return prepared;
      },
      onSend: (file) async {
        expect(identical(file, prepared), isTrue);
        sends++;
      },
    );
    await tester.pumpAndSettle();
    expect(prepares, 1);
    expect(sends, 0);
    expect(find.text('会议资料.pdf'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    await _pressSend(tester);
    await tester.pumpAndSettle();
    expect(sends, 1);
    expect(find.text('打开文件'), findsOneWidget);
  });

  for (final entry in {
    'load_failed': '文件尚未准备好',
    'read_external_storage_denied': '无法访问这个文件',
    'multiple_request': '已有文件选择窗口打开',
    'UNKNOWN_NATIVE_FAILURE': '暂时无法选择文件',
  }.entries) {
    testWidgets('picker ${entry.key} gives safe Chinese feedback', (
      tester,
    ) async {
      await _open(
        tester,
        picker: () async => throw PlatformException(
          code: entry.key,
          message: 'internal private/path and SDK DETAILS',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.textContaining('SDK DETAILS'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '选择文件'))
            .onPressed,
        isNotNull,
      );
    });
  }

  testWidgets('preparation is visible and is cancelled on leaving', (
    tester,
  ) async {
    final preparation = Completer<PreparedFileAttachment>();
    bool Function()? cancelled;
    final discarded = <PreparedFileAttachment>[];
    await _open(
      tester,
      picker: () async => _PickedFile('cloud.pdf'),
      prepare: (_, {isCancelled}) {
        cancelled = isCancelled;
        return preparation.future;
      },
      discard: (file) async => discarded.add(file),
    );
    expect(find.text('正在准备文件，请稍候…'), findsOneWidget);
    expect(cancelled!(), isFalse);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(cancelled!(), isTrue);
    preparation.complete(prepared);
    await tester.pumpAndSettle();
    expect(discarded, [prepared]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preparation errors preserve actionable service feedback', (
    tester,
  ) async {
    await _open(
      tester,
      picker: () async => _PickedFile('large.pdf'),
      prepare: (_, {isCancelled}) async => throw const ApiError('文件不能超过 90 MB'),
    );
    await tester.pumpAndSettle();
    expect(find.text('文件不能超过 90 MB'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('leaving selected file cleans only the prepared local copy', (
    tester,
  ) async {
    final discarded = <PreparedFileAttachment>[];
    await _open(
      tester,
      picker: () async => _PickedFile('provider.pdf'),
      discard: (file) async => discarded.add(file),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(discarded, [prepared]);
  });

  testWidgets('reselection cancel retains the current attachment', (
    tester,
  ) async {
    var picks = 0;
    final discarded = <PreparedFileAttachment>[];
    await _open(
      tester,
      picker: () async => ++picks == 1 ? _PickedFile('provider.pdf') : null,
      discard: (file) async => discarded.add(file),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新选择'));
    await tester.pumpAndSettle();
    expect(find.text('会议资料.pdf'), findsOneWidget);
    expect(discarded, isEmpty);
  });

  testWidgets('replacing selection cleans previous copy, not the new one', (
    tester,
  ) async {
    var prepares = 0;
    final discarded = <PreparedFileAttachment>[];
    const replacement = PreparedFileAttachment(
      path: '/private/test-account/second.zip',
      name: '工作文档.zip',
      bytes: 4096,
    );
    await _open(
      tester,
      picker: () async => _PickedFile('provider.pdf'),
      prepare: (_, {isCancelled}) async =>
          ++prepares == 1 ? prepared : replacement,
      discard: (file) async => discarded.add(file),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新选择'));
    await tester.pumpAndSettle();
    expect(find.text('工作文档.zip'), findsOneWidget);
    expect(discarded, [prepared]);
  });

  testWidgets(
    'queued file immediately returns to chat and late failure preserves copy',
    (tester) async {
      final completion = Completer<void>();
      final discarded = <PreparedFileAttachment>[];
      var sends = 0;
      await _open(
        tester,
        picker: () async => _PickedFile('provider.pdf'),
        discard: (file) async => discarded.add(file),
        onSendWithQueue: (file, {onQueued}) {
          sends++;
          onQueued!();
          return completion.future;
        },
      );
      await tester.pumpAndSettle();
      await _pressSend(tester);
      await tester.pumpAndSettle();
      expect(sends, 1);
      expect(find.text('打开文件'), findsOneWidget);
      expect(find.byType(FileAttachmentPage), findsNothing);
      expect(discarded, isEmpty);
      completion.completeError(StateError('terminal native send failure'));
      await tester.pumpAndSettle();
      expect(discarded, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late acknowledgement cannot pop a newly opened route after queue transfer',
    (tester) async {
      final completion = Completer<void>();
      var sends = 0;
      await _open(
        tester,
        picker: () async => _PickedFile('provider.pdf'),
        onSendWithQueue: (_, {onQueued}) {
          sends++;
          onQueued!();
          return completion.future;
        },
      );
      await tester.pumpAndSettle();
      await _pressSend(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开文件'));
      await tester.pumpAndSettle();
      expect(find.byType(FileAttachmentPage), findsOneWidget);
      completion.complete();
      await tester.pumpAndSettle();
      expect(find.byType(FileAttachmentPage), findsOneWidget);
      expect(sends, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'send is explicit, single-flight and queue owns successful file',
    (tester) async {
      final sending = Completer<void>();
      final discarded = <PreparedFileAttachment>[];
      var sends = 0;
      await _open(
        tester,
        picker: () async => _PickedFile('provider.pdf'),
        discard: (file) async => discarded.add(file),
        onSend: (_) {
          sends++;
          return sending.future;
        },
      );
      await tester.pumpAndSettle();
      expect(sends, 0);
      await _pressSend(tester);
      expect(sends, 1);
      final sendButton = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(sendButton.onPressed, isNull);
      await tester.tap(find.text('返回聊天'));
      await tester.pumpAndSettle();
      expect(discarded, isEmpty);
      sending.complete();
      await tester.pumpAndSettle();
      expect(discarded, isEmpty);
    },
  );

  testWidgets('pre-queue send failure stays on page and retries same file', (
    tester,
  ) async {
    var sends = 0;
    final discarded = <PreparedFileAttachment>[];
    await _open(
      tester,
      picker: () async => _PickedFile('provider.pdf'),
      discard: (file) async => discarded.add(file),
      onSend: (file) async {
        expect(identical(file, prepared), isTrue);
        if (++sends == 1) throw StateError('raw token and SDK text');
      },
    );
    await tester.pumpAndSettle();
    await _pressSend(tester);
    await tester.pumpAndSettle();
    expect(find.text('文件暂时未能发送，请重试。'), findsOneWidget);
    expect(find.textContaining('raw token'), findsNothing);
    expect(find.text('会议资料.pdf'), findsOneWidget);
    await _pressSend(tester);
    await tester.pumpAndSettle();
    expect(sends, 2);
    expect(discarded, isEmpty);
  });

  testWidgets('send failure after leaving cleans the unqueued copy', (
    tester,
  ) async {
    final sending = Completer<void>();
    final discarded = <PreparedFileAttachment>[];
    await _open(
      tester,
      picker: () async => _PickedFile('provider.pdf'),
      discard: (file) async => discarded.add(file),
      onSend: (_) => sending.future,
    );
    await tester.pumpAndSettle();
    await _pressSend(tester);
    await tester.tap(find.text('返回聊天'));
    await tester.pumpAndSettle();
    expect(discarded, isEmpty);
    sending.completeError(StateError('never queued'));
    await tester.pumpAndSettle();
    expect(discarded, [prepared]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('timeout releases UI but never duplicates or sends a late pick', (
    tester,
  ) async {
    final picking = Completer<PlatformFile?>();
    var picks = 0;
    var prepares = 0;
    await _open(
      tester,
      picker: () {
        picks++;
        return picking.future;
      },
      timeout: const Duration(seconds: 2),
      prepare: (file, {isCancelled}) async {
        prepares++;
        return prepared;
      },
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('文件选择尚未完成'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '选择文件'))
          .onPressed,
      isNull,
    );
    picking.complete(_PickedFile('late.pdf'));
    await tester.pumpAndSettle();
    expect(picks, 1);
    expect(prepares, 0);
    expect(find.text('会议资料.pdf'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '选择文件'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'new page cannot overlap a picker after previous page is closed',
    (tester) async {
      final picking = Completer<PlatformFile?>();
      var picks = 0;
      await _open(
        tester,
        picker: () {
          picks++;
          return picking.future;
        },
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开文件'));
      await tester.pumpAndSettle();
      expect(picks, 1);
      expect(find.textContaining('已有文件选择窗口打开'), findsOneWidget);
      picking.complete(_PickedFile('late.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('会议资料.pdf'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large text and narrow screens keep actions reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _open(
      tester,
      picker: () async => _PickedFile('provider.pdf'),
      scale: 2,
      prepare: (_, {isCancelled}) async => const PreparedFileAttachment(
        path: '/private/test-account/long.pdf',
        name: '这是一个很长的会议资料文件名称_最终确认版本_2026_十月.pdf',
        bytes: 40 * 1024 * 1024,
      ),
    );
    await tester.pumpAndSettle();
    for (final finder in [
      find.widgetWithText(FilledButton, '发送文件'),
      find.widgetWithText(OutlinedButton, '重新选择'),
      find.widgetWithText(TextButton, '取消'),
    ]) {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(finder);
      expect(bounds.height, greaterThanOrEqualTo(48));
      expect(bounds.bottom, lessThanOrEqualTo(568));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('file confirmation visual uses bundled product fonts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _open(tester, picker: () async => _PickedFile('provider.pdf'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/file-attachment-confirmation.png'),
    );
  });
}
