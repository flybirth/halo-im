import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/shared.dart';

void main() {
  testWidgets('detail event bursts coalesce and refresh does not move content', (
    tester,
  ) async {
    final changes = StreamController<void>.broadcast();
    addTearDown(changes.close);
    final pending = <Completer<String>>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: DataPage<String>(
          title: '资料',
          changes: changes.stream,
          load: () {
            final request = Completer<String>();
            pending.add(request);
            return request.future;
          },
          content: (_, data, _) =>
              Align(alignment: Alignment.topLeft, child: Text(data)),
        ),
      ),
    );
    expect(pending, hasLength(1));
    for (var i = 0; i < 50; i++) {
      changes.add(null);
    }
    await tester.pump();
    expect(pending, hasLength(1));
    pending[0].complete('资料');
    await tester.pump();
    expect(pending, hasLength(2));
    final refreshingPosition = tester.getTopLeft(find.text('资料').last);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    pending[1].complete('资料');
    await tester.pumpAndSettle();
    expect(pending, hasLength(2));
    expect(tester.getTopLeft(find.text('资料').last), refreshingPosition);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    // In-flight requests must not setState or start queued work after disposal.
    changes.add(null);
    await tester.pump();
    changes.add(null);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    pending.last.complete('已离开');
    await tester.pump();
    expect(pending, hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed refresh keeps visible data and offers retry', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: DataPage<String>(
          title: '资料',
          load: () async {
            attempts++;
            if (attempts == 2) throw Exception('连接中断');
            return '已加载的资料';
          },
          content: (_, data, _) => Center(child: Text(data)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('已加载的资料'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, 3);
    expect(find.byType(MaterialBanner), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('error state can scroll on a short large-text screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 220);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(body: StateMessage('连接暂时不可用，请稍后重试。', retry: () {})),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('重试'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposed detail state cannot start a late mutation', (
    tester,
  ) async {
    late DataPageState<String> state;
    await tester.pumpWidget(
      MaterialApp(
        home: DataPage<String>(
          title: '资料',
          load: () async => '已有内容',
          content: (_, data, current) {
            state = current;
            return Text(data);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    var requests = 0;
    expect(await state.mutate(() async => requests++), isFalse);
    expect(requests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('text prompt owns its field through exit and submits only once', (
    tester,
  ) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await promptText(context, '修改备注', initial: '原备注');
              },
              child: const Text('编辑'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '新备注');
    final submit = tester
        .widget<FilledButton>(find.byType(FilledButton))
        .onPressed!;
    submit();
    submit();
    await tester.pump();
    expect(result, '新备注', reason: 'No arbitrary 300ms wait after confirmation');
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirmation ignores double submit without popping its page', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await confirmAction(context, '确认操作', '确认继续？');
              },
              child: const Text('打开确认'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开确认'));
    await tester.pumpAndSettle();
    final accept = tester
        .widget<FilledButton>(find.byType(FilledButton))
        .onPressed!;
    accept();
    accept();
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('打开确认'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('multi-line prompt stays usable on short screen with keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => promptText(context, '填写申请说明', lines: 4),
              child: const Text('编辑'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
