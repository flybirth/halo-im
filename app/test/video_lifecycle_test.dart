import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/media_message.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'support/fakes.dart';
import 'support/preview_video_platform.dart';

class _ControlledVideoPlatform extends PreviewVideoPlatform {
  final streams = <int, StreamController<VideoEvent>>{};
  int plays = 0;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      (streams[playerId] = StreamController<VideoEvent>.broadcast(
        sync: true,
      )).stream;
  void initialize(int id) => streams[id]!.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 30),
      size: const Size(1920, 1080),
    ),
  );
  @override
  Future<void> play(int playerId) async {
    plays++;
    await super.play(playerId);
  }

  @override
  Future<void> dispose(int playerId) async {
    await super.dispose(playerId);
    unawaited(streams[playerId]?.close());
  }
}

void main() {
  late VideoPlayerPlatform original;
  late _ControlledVideoPlatform platform;
  setUp(() {
    original = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform = _ControlledVideoPlatform();
  });
  tearDown(() => VideoPlayerPlatform.instance = original);

  Future<void> open(
    WidgetTester tester, {
    GlobalKey<NavigatorState>? navigator,
    AppController? app,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        navigatorKey: navigator,
        home: VideoMessagePage(
          url: 'https://media.example.test/test.mp4',
          app: app,
        ),
      ),
    );
    await tester.pump();
    expect(platform.streams, hasLength(1));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'initializing video never starts in background or resumes unexpectedly',
    (tester) async {
      await open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      platform.initialize(1);
      await tester.pumpAndSettle();
      expect(platform.played, isFalse);
      expect(platform.plays, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(platform.plays, 0);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(platform.played, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(platform.played, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(platform.played, isFalse);
      await close(tester);
    },
  );

  testWidgets(
    'covered route cannot start or resume audio behind another page',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await open(tester, navigator: navigator);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('另一页面')),
        ),
      );
      await tester.pumpAndSettle();
      platform.initialize(1);
      await tester.pumpAndSettle();
      expect(platform.plays, 0);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(platform.plays, 0);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(platform.played, isTrue);
      await close(tester);
    },
  );

  testWidgets('active call pauses video and disables competing playback', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 2),
    );
    await open(tester, app: app);
    platform.initialize(1);
    await tester.pumpAndSettle();
    expect(platform.played, isTrue);
    app.calls.phase = CallPhase.ringing;
    // A simulated call-state signal, with no network/RTC/device access.
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.calls.notifyListeners();
    await tester.pumpAndSettle();
    expect(platform.played, isFalse);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '播放',
            ),
          )
          .onPressed,
      isNull,
    );
    app.calls.phase = CallPhase.idle;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.calls.notifyListeners();
    await tester.pumpAndSettle();
    expect(platform.played, isFalse);
    await close(tester);
    app.dispose();
  });

  testWidgets(
    'decoder errors become visible and retry creates a fresh player',
    (tester) async {
      await open(tester);
      platform.initialize(1);
      await tester.pumpAndSettle();
      platform.streams[1]!.addError(
        PlatformException(code: 'VideoError', message: 'decoder failed'),
      );
      await tester.pumpAndSettle();
      expect(find.text('视频暂时无法播放，请重试或选择其他视频'), findsOneWidget);
      expect(find.text('重新加载'), findsOneWidget);
      await tester.tap(find.text('重新加载'));
      await tester.pump();
      await tester.pump();
      platform.initialize(2);
      await tester.pumpAndSettle();
      expect(platform.created, 2);
      expect(platform.played, isTrue);
      expect(find.text('重新加载'), findsNothing);
      await close(tester);
    },
  );

  testWidgets('leaving during initialization never plays disposed video', (
    tester,
  ) async {
    await open(tester);
    await close(tester);
    expect(platform.plays, 0);
    expect(platform.disposed, 1);
  });

  testWidgets('slow loading stops waiting and offers an explicit retry', (
    tester,
  ) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.text('视频加载超时，请检查网络后重试'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(platform.plays, 0);
    await close(tester);
  });
}
