import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/shell_launch_view.dart';

void main() {
  testWidgets('keeps startup status and retry usable with reduced motion', (
    tester,
  ) async {
    var retries = 0;
    final stage = ValueNotifier(ShellLaunchStage.routing);
    addTearDown(stage.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(1.8),
          ),
          child: ValueListenableBuilder(
            valueListenable: stage,
            builder: (context, value, _) => ShellLaunchView(
              stage: value,
              onRetry: () {
                retries++;
                stage.value = ShellLaunchStage.routing;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正在选择连接线路'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNotNull,
    );

    stage.value = ShellLaunchStage.loading;
    await tester.pumpAndSettle();
    expect(find.text('正在加载 Halo'), findsOneWidget);

    stage.value = ShellLaunchStage.failed;
    await tester.pumpAndSettle();
    expect(find.text('暂时无法打开 Halo'), findsOneWidget);
    await tester.tap(find.text('重新连接'));
    await tester.pumpAndSettle();
    expect(retries, 1);
    expect(find.text('正在选择连接线路'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
