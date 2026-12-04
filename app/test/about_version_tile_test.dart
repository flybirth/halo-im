import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/ui/about_version_tile.dart';

void main() {
  Future<void> mount(
    WidgetTester tester, {
    Uri? uri,
    bool enabled = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TickerMode(
            enabled: enabled,
            child: AboutVersionTile(
              versionLabel: '版本 0.3.8',
              currentOrigin: () => uri,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.tap(find.text('版本 0.3.8'));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('five taps reveal only origin and copy with feedback', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await mount(
      tester,
      uri: Uri.parse('https://im.example.test/path?token=secret#frag'),
    );
    await tap(tester, 4);
    expect(find.text('当前线路'), findsNothing);
    await tap(tester, 1);
    expect(find.text('当前线路'), findsOneWidget);
    expect(find.text('https://im.example.test'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    await tester.tap(find.byTooltip('复制当前线路'));
    await tester.pump();
    expect(copied, 'https://im.example.test');
    expect(find.text('已复制'), findsOneWidget);
  });

  testWidgets('slow taps reset the sequence', (tester) async {
    await mount(tester);
    await tap(tester, 4);
    await tester.pump(const Duration(milliseconds: 1501));
    await tap(tester, 1);
    expect(find.text('当前线路'), findsNothing);
    await tap(tester, 4);
    expect(find.text('暂未连接'), findsOneWidget);
    expect(find.byTooltip('复制当前线路'), findsNothing);
  });

  testWidgets('hiding the tab clears diagnostics', (tester) async {
    final uri = Uri.parse('https://im.example.test');
    await mount(tester, uri: uri);
    await tap(tester, 5);
    await mount(tester, uri: uri, enabled: false);
    await mount(tester, uri: uri);
    expect(find.text('当前线路'), findsNothing);
  });

  testWidgets('covered route clears diagnostics', (tester) async {
    await mount(tester);
    await tap(tester, 5);
    final navigator = Navigator.of(
      tester.element(find.byType(AboutVersionTile)),
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('下一页')),
      ),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('当前线路'), findsNothing);
  });

  testWidgets('background resets partial and revealed tap states', (
    tester,
  ) async {
    await mount(tester);
    await tap(tester, 4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tap(tester, 1);
    expect(find.text('当前线路'), findsNothing);
    await tap(tester, 4);
    expect(find.text('当前线路'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('当前线路'), findsNothing);
  });

  testWidgets('credentials are never displayed or copied', (tester) async {
    await mount(
      tester,
      uri: Uri.parse('https://user:password@im.example.test'),
    );
    await tap(tester, 5);
    expect(find.text('暂未连接'), findsOneWidget);
    expect(find.byTooltip('复制当前线路'), findsNothing);
    expect(find.textContaining('password'), findsNothing);
  });

  testWidgets('small viewport and large text do not overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, uri: Uri.parse('https://imcdn11.example.test'));
    await tap(tester, 5);
    expect(tester.takeException(), isNull);
  });
}
