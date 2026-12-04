import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/main.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/live_pages.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppController appFor(ApiFixture fixture) {
    final im = OpenImService(fixture.origins, 2);
    addTearDown(im.dispose);
    return AppController(api: fixture.api, vault: fixture.vault, im: im)
      ..initializing = false;
  }

  testWidgets('login uses Halo identity without an internal preview badge', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    await tester.pumpWidget(LinkxApp(app: appFor(fixture)));
    await tester.pumpAndSettle();

    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Halo');
    expect(find.text('登录'), findsWidgets);
    expect(find.text('使用账号和密码登录。'), findsOneWidget);
    expect(find.textContaining('体验版'), findsNothing);
    expect(find.textContaining('Preview'), findsNothing);
    expect(find.textContaining('Flutter'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('meeting creation presents actions without backend commentary', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: MeetingCreatePage(app: appFor(fixture)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('会议主题'), findsOneWidget);
    expect(find.text('会议密码（可选）'), findsOneWidget);
    expect(find.text('开启会议'), findsOneWidget);
    expect(find.textContaining('后台配置'), findsNothing);
    expect(fixture.adapter.requests, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'live guidance describes available features without legacy detail',
    (tester) async {
      final fixture = ApiFixture((_) => ok([]));
      fixture.vault.session = session();
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: LiveCenterPage(app: appFor(fixture)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('当前暂无直播'), findsOneWidget);
      expect(find.text('在这里观看直播、参与聊天和连麦。如需开播或共享屏幕，请使用电脑版。'), findsNothing);
      await tester.tap(find.byTooltip('更多直播操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('观看说明'));
      await tester.pumpAndSettle();
      expect(find.text('在这里观看直播、参与聊天和连麦。如需开播或共享屏幕，请使用电脑版。'), findsOneWidget);
      expect(find.textContaining('旧版'), findsNothing);
      expect(find.textContaining('审批流程'), findsNothing);
      expect(
        fixture.adapter.requests.every((value) => value.method == 'GET'),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
