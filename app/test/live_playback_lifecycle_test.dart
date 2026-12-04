import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/core/system_realtime.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/in_app_float.dart';
import 'package:linkx_flutter/ui/live_pages.dart';

import 'support/fakes.dart';
import 'support/fake_live_playback.dart';

void main() {
  late FakeLivePlayback platform;
  late AppController app;
  setUp(() {
    platform = FakeLivePlayback(deferInitialization: true);
    final fixture = ApiFixture(
      (request) => request.path.endsWith('/status')
          ? ok({
              'title': '测试直播',
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/live/a',
            })
          : ok({'messages': []}),
    );
    fixture.vault.session = session();
    app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 2),
    );
  });
  tearDown(() {
    app.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    GlobalKey<NavigatorState>? navigator,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        navigatorKey: navigator,
        home: LiveWatchPage(
          app: app,
          streamId: 'live_test',
          playbackFactory: () => platform,
          realtimeFactory: (api) => SystemRealtimeClient(
            api: api,
            socketFactory: (_) async => throw StateError('offline fixture'),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    for (var i = 0; i < 10 && platform.created == 0; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(platform.created, 1);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(tester.takeException(), isNull);
  }

  void notifyCall(CallPhase phase) {
    app.calls.phase = phase;
    // Synthetic state signal only; no RTC, microphone, server or real call.
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.calls.notifyListeners();
  }

  void notifyMeeting(bool active) {
    app.meetingActive = active;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.notifyListeners();
  }

  testWidgets(
    'manual pause persists while covered playback resumes only by prior intent',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await open(tester, navigator: navigator);
      platform.initialize();
      await settle(tester);
      expect(platform.played, isTrue);
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      expect(platform.played, isFalse);
      final plays = platform.plays;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(platform.plays, plays);
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      expect(platform.played, isTrue);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('分享给联系人')),
        ),
      );
      await settle(tester);
      expect(platform.played, isFalse);
      navigator.currentState!.pop();
      await settle(tester);
      expect(platform.played, isTrue);
      expect(platform.created, 1);
      await close(tester);
    },
  );

  testWidgets(
    'incoming call blocks late initialization and meeting overlap controls restoration',
    (tester) async {
      await open(tester);
      notifyCall(CallPhase.ringing);
      platform.initialize();
      await settle(tester);
      expect(platform.plays, 0);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (value) => value is IconButton && value.tooltip == '播放/暂停',
              ),
            )
            .onPressed,
        isNull,
      );
      notifyMeeting(true);
      notifyCall(CallPhase.idle);
      await settle(tester);
      expect(platform.plays, 0);
      notifyMeeting(false);
      await settle(tester);
      expect(platform.played, isTrue);
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      notifyCall(CallPhase.ringing);
      await settle(tester);
      notifyCall(CallPhase.idle);
      await settle(tester);
      expect(platform.played, isFalse);
      await close(tester);
    },
  );

  testWidgets('shrinking keeps the player and returning reuses it', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: app.navigatorKey,
        theme: LinkxTheme.light,
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            Align(
              alignment: Alignment.topRight,
              child: InAppFloatChips(app: app),
            ),
          ],
        ),
        home: const Scaffold(body: Text('聊天还在')),
      ),
    );
    // push completes only when the route is popped. Waiting here never
    // reaches the shrink button.
    app.navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => LiveWatchPage(
          app: app,
          streamId: 'live_test',
          playbackFactory: () => platform,
          realtimeFactory: (api) => SystemRealtimeClient(
            api: api,
            socketFactory: (_) async => throw StateError('offline fixture'),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    for (var i = 0; i < 10 && platform.created == 0; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    platform.initialize();
    await settle(tester);
    expect(platform.played, isTrue);
    expect(platform.created, 1);
    await tester.tap(find.byTooltip('收起直播'));
    await settle(tester);
    expect(find.text('聊天还在'), findsOneWidget);
    expect(find.text('返回直播'), findsOneWidget);
    expect(find.byType(LiveWatchPage), findsNothing);
    expect(app.liveFloat?.minimized, isTrue);
    expect(platform.played, isTrue);
    expect(platform.disposed, 0);
    expect(platform.created, 1);
    await tester.tap(find.text('返回直播'));
    await settle(tester);
    expect(find.byType(LiveWatchPage), findsOneWidget);
    expect(platform.created, 1);
    expect(platform.played, isTrue);
    expect(platform.disposed, 0);
    await tester.tap(find.byTooltip('收起直播'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('live-float-close')));
    await settle(tester);
    expect(find.text('聊天还在'), findsOneWidget);
    expect(platform.disposed, 1);
    expect(app.liveFloat, isNull);
  });

  testWidgets('leaving a pending initialization releases decoder and timeout', (
    tester,
  ) async {
    await open(tester);
    await close(tester);
    expect(platform.plays, 0);
    expect(platform.disposed, 1);
    await tester.pump(const Duration(seconds: 21));
    expect(tester.takeException(), isNull);
  });
}
