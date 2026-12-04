import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/ui/live_pages.dart';

import 'support/fakes.dart';

class _CenterFixture {
  _CenterFixture() {
    business = ApiFixture((request) {
      if (request.path.endsWith('/live/list')) {
        listReads++;
        return ok(streams);
      }
      if (request.path.endsWith('/live/status')) {
        // A stopped room exercises navigation without creating a native player.
        return ok({'status': 'stopped', 'title': '已结束测试直播'});
      }
      return ok(<String, dynamic>{});
    });
    business.vault.session = session(user: 'self');
    app = AppController(
      api: business.api,
      vault: business.vault,
      im: OpenImService(business.origins, 2),
    )..authenticated = true;
    app.im
      ..ready = true
      ..userId = 'self';
  }

  late final ApiFixture business;
  late final AppController app;
  final navigator = GlobalKey<NavigatorState>();
  final streams = <Map<String, dynamic>>[];
  int listReads = 0;

  void addStream() =>
      streams.add({'stream_id': 'live_return_refresh_test', 'title': '列表测试直播'});
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, _CenterFixture fixture) async {
  addTearDown(fixture.app.dispose);
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: fixture.navigator,
      home: LiveCenterPage(app: fixture.app),
    ),
  );
  await _settle(tester);
  expect(fixture.listReads, 1);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _settle(tester);
  expect(tester.takeException(), isNull);
}

void _navigationTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(
    name,
    (tester) => HttpOverrides.runZoned(
      () => body(tester),
      // Keep the real watch route/lifecycle, but fail optional realtime before
      // opening any socket. Business requests use the in-memory Dio adapter.
      createHttpClient: (_) =>
          throw const SocketException('Offline widget test'),
    ),
  );
}

void main() {
  _navigationTest(
    'returning from a live card refreshes the stopped-room list',
    (tester) async {
      final fixture = _CenterFixture()..addStream();
      await _open(tester, fixture);
      await tester.tap(find.text('列表测试直播'));
      await _settle(tester);
      expect(find.byType(LiveWatchPage), findsOneWidget);
      expect(fixture.listReads, 1);

      fixture.streams.clear();
      fixture.navigator.currentState!.pop();
      await _settle(tester);

      expect(fixture.listReads, 2);
      expect(find.text('列表测试直播'), findsNothing);
      expect(find.text('当前暂无直播'), findsOneWidget);
      await _close(tester);
    },
  );

  _navigationTest('returning from an ID entry also refreshes the live list', (
    tester,
  ) async {
    final fixture = _CenterFixture();
    await _open(tester, fixture);
    await tester.tap(find.text('通过 ID 观看'));
    await _settle(tester);
    await tester.enterText(
      find.byType(TextFormField),
      'live_return_refresh_test',
    );
    await tester.tap(find.text('确认'));
    await _settle(tester);
    expect(find.byType(LiveWatchPage), findsOneWidget);
    expect(fixture.listReads, 1);

    fixture.addStream();
    fixture.navigator.currentState!.pop();
    await _settle(tester);

    expect(fixture.listReads, 2);
    expect(find.text('列表测试直播'), findsOneWidget);
    await _close(tester);
  });

  _navigationTest(
    'finishing a watch route does not refresh a disposed live center',
    (tester) async {
      final fixture = _CenterFixture()..addStream();
      await _open(tester, fixture);
      final centerRoute = ModalRoute.of(
        tester.element(find.byType(LiveCenterPage)),
      )!;
      await tester.tap(find.text('列表测试直播'));
      await _settle(tester);
      fixture.navigator.currentState!.removeRoute(centerRoute);
      await _settle(tester);
      expect(find.byType(LiveCenterPage, skipOffstage: false), findsNothing);

      unawaited(
        fixture.navigator.currentState!.pushReplacement<void, void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('已离开直播')),
          ),
        ),
      );
      await _settle(tester);

      expect(find.text('已离开直播'), findsOneWidget);
      expect(fixture.listReads, 1);
      await _close(tester);
    },
  );
}
