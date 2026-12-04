import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/core/system_realtime.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/live/live_controller.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/session_invite_page.dart';
import 'package:linkx_flutter/ui/live_pages.dart';

import 'support/fakes.dart';
import 'support/fake_live_playback.dart';

// Offline layout fixture only: this slide is not a real stream or proof of
// camera/network interoperability. The actual player is replaced for tests.
Widget conferencePreview() => ColoredBox(
  color: const Color(0xff101c35),
  child: FittedBox(
    child: SizedBox(
      width: 640,
      height: 360,
      child: Padding(
        padding: const EdgeInsets.all(42),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '会议画面 · 布局示意',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Color(0xff94a9ce), fontSize: 16),
            ),
            const Spacer(),
            const Text(
              '让每一次协作\n都有清晰的方向',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                color: Colors.white,
                fontSize: 40,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 24),
            Container(width: 64, height: 4, color: const Color(0xff3976ff)),
            const SizedBox(height: 18),
            const Text(
              '同步目标  /  分享进展  /  共同成长',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Color(0xffa8b9d6), fontSize: 17),
            ),
          ],
        ),
      ),
    ),
  ),
);

class WatchFixture {
  WatchFixture({
    List<Map<String, dynamic>> streams = const [],
    this.speakers = const [],
    FakeLivePlayback? playback,
  }) : platform = playback ?? FakeLivePlayback(view: conferencePreview()) {
    business = ApiFixture((request) {
      if (request.path.endsWith('/list')) return ok(streams);
      if (request.path.endsWith('/status')) {
        if (failStatus) return reply({}, status: 503);
        return ok({
          'status': status,
          'title': '团队协作大会',
          'creator_name': '张帆',
          'viewer_count': 3,
          'speakers': speakers,
          'playback_url': 'webrtc://live.example.test/live/stream?signature=never-copy-this',
          'playback_hls_url': 'https://live.example.test/live/stream.m3u8?signature=never-copy-this',
        });
      }
      if (request.path.endsWith('/send')) {
        sends++;
        if (failSend) return reply({}, status: 502);
        return pendingSend?.future ??
            ok({'id': 100, 'user_id': 'self', 'content': '已发送'});
      }
      return ok({'messages': rows});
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
  final List<Map<String, dynamic>> speakers;
  final FakeLivePlayback platform;
  String status = 'live';
  bool failSend = false, failStatus = false;
  int sends = 0;
  Completer<ResponseBody>? pendingSend;
  final rows = <Map<String, dynamic>>[
    {
      'id': 1,
      'user_id': 'member',
      'user_name': '张帆',
      'content': '这次的目标很清晰，期待接下来的分享。',
      'created_at': '2026-10-23 18:09:05',
    },
    {
      'id': 2,
      'user_id': 'self',
      'user_name': '我',
      'content': '已经做好记录了。',
      'created_at': '2026-10-23 18:10:00',
    },
    {
      'id': 3,
      'user_id': 'member-b',
      'user_name': '林悦',
      'content': '收到，大家一起加油！',
      'created_at': '2026-10-23 18:11:00',
    },
  ];
}

// Models native playback whose first-frame event requires a mounted surface.
// An established audio-only connection intentionally never sets hasVideo.
class PendingMediaPlayback extends FakeLivePlayback {
  bool firstVideo = false, audioOnly = false;
  @override
  bool get hasVideo => firstVideo;
  @override
  bool get buffering => playing && !firstVideo && !audioOnly;

  void renderFirstVideo() {
    firstVideo = true;
    notifyListeners();
  }

  void receiveAudioOnly() {
    audioOnly = true;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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

  Future<void> settle(
    WidgetTester tester, {
    bool settleAnimations = true,
  }) async {
    // Dio's body/response streams cross the real event loop even with a fake
    // adapter. Flush both loops before settling frame-only animations.
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    if (settleAnimations) await tester.pumpAndSettle();
  }

  Future<WatchFixture> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    FakeLivePlayback? playback,
    bool settleAnimations = true,
    List<Map<String, dynamic>> speakers = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final f = WatchFixture(playback: playback, speakers: speakers);
    addTearDown(f.app.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('live-watch-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: LiveWatchPage(
            app: f.app,
            streamId: 'conference_demo',
            playbackFactory: () => f.platform,
            realtimeFactory: (api) => SystemRealtimeClient(
              api: api,
              socketFactory: (_) async => throw StateError('offline fixture'),
            ),
          ),
        ),
      ),
    );
    await settle(tester, settleAnimations: settleAnimations);
    if (!settleAnimations) {
      // Complete route/ticker visibility without pumpAndSettle, which must
      // not wait for the intentionally persistent first-frame spinner.
      for (var i = 0; i < 12 && !f.platform.played; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await settle(tester, settleAnimations: false);
      }
    }
    expect(f.platform.created, 1);
    expect(f.platform.played, isTrue);
    expect(tester.takeException(), isNull);
    return f;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(tester.takeException(), isNull);
  }

  LiveController controller(WidgetTester tester) => tester
      .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
      .map((widget) => widget.listenable)
      .whereType<LiveController>()
      .single;

  const toggle = ValueKey('live-discussion-toggle');
  const input = ValueKey('live-discussion-input');
  const panel = ValueKey('live-discussion-panel');

  testWidgets('watching opens only the low-latency URL', (tester) async {
    final f = await open(tester);
    expect(f.platform.openedUrls, hasLength(1));
    expect(f.platform.openedUrls.single, startsWith('webrtc://'));
    expect(f.platform.openedUrls.single, isNot(contains('.m3u8')));
    await close(tester);
  });

  testWidgets('renderer is mounted before first frame and stays mounted', (
    tester,
  ) async {
    final playback = PendingMediaPlayback();
    final f = await open(tester, playback: playback, settleAnimations: false);
    expect(playback.hasVideo, isFalse);
    expect(find.byKey(FakeLivePlayback.viewKey), findsOneWidget);
    expect(find.text('正在连接快直播…'), findsOneWidget);
    expect(find.text('正在收听直播'), findsNothing);
    final surface = tester.element(find.byKey(FakeLivePlayback.viewKey));

    playback.renderFirstVideo();
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.element(find.byKey(FakeLivePlayback.viewKey)), same(surface));
    await tester.tap(find.byKey(toggle));
    await settle(tester);
    await tester.tap(find.byTooltip('横屏观看'));
    await settle(tester);
    expect(tester.element(find.byKey(FakeLivePlayback.viewKey)), same(surface));
    expect(f.platform.created, 1);
    await close(tester);
  });

  testWidgets('audio-only live connection stops waiting and remains pausable', (
    tester,
  ) async {
    final playback = PendingMediaPlayback();
    await open(tester, playback: playback, settleAnimations: false);
    playback.receiveAudioOnly();
    await settle(tester);
    expect(playback.hasVideo, isFalse);
    expect(playback.playing, isTrue);
    expect(find.text('正在收听直播'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('正在连接快直播…'), findsNothing);
    await tester.tap(find.byTooltip('播放/暂停'));
    await settle(tester);
    expect(playback.playing, isFalse);
    expect(find.text('正在收听直播'), findsNothing);
    expect(find.text('已暂停直播'), findsOneWidget);
    await close(tester);
  });

  testWidgets(
    'buffering preserves pause intent without rebuilding the player',
    (tester) async {
      final f = await open(tester);
      f.platform.setBuffering(true, playing: false);
      await tester.pump();
      expect(find.text('正在恢复直播…'), findsOneWidget);
      expect(controller(tester).wantsPlayback, isTrue);
      // Transport has stopped producing frames, but the button must toggle the
      // user's existing play intent instead of inferring intent from transport.
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      expect(controller(tester).wantsPlayback, isFalse);
      expect(find.text('已暂停直播'), findsOneWidget);
      expect(find.text('正在恢复直播…'), findsNothing);
      expect(f.platform.created, 1);
      await close(tester);
    },
  );

  testWidgets('terminal failure is visible and only explicit retry reopens', (
    tester,
  ) async {
    final f = await open(tester);
    f.platform.fail('webrtc://live.example.test/live/stream?txSecret=private');
    await settle(tester);
    expect(find.text('快直播连接暂时中断，请点击重试'), findsOneWidget);
    expect(find.textContaining('txSecret'), findsNothing);
    expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
    await tester.runAsync(() => controller(tester).refresh());
    await settle(tester);
    expect(f.platform.created, 1);
    await tester.tap(find.text('重试播放'));
    await settle(tester);
    expect(f.platform.created, 2);
    expect(f.platform.played, isTrue);
    expect(find.text('重试播放'), findsNothing);
    await close(tester);
  });

  testWidgets('ended broadcast removes stale picture and disables playback', (
    tester,
  ) async {
    final f = await open(tester);
    f.status = 'stopped';
    await tester.runAsync(() => controller(tester).refresh());
    await settle(tester);
    expect(find.text('直播尚未开始或已结束'), findsOneWidget);
    expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
    final control = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '播放/暂停',
      ),
    );
    expect(control.onPressed, isNull);
    expect(f.platform.played, isFalse);
    expect(f.platform.created, 1);
    await close(tester);
  });

  testWidgets('failed status refresh does not cover a healthy live picture', (
    tester,
  ) async {
    final f = await open(tester);
    f.failStatus = true;
    await tester.runAsync(() => controller(tester).refresh());
    await settle(tester);
    expect(f.platform.played, isTrue);
    expect(find.byKey(FakeLivePlayback.viewKey), findsOneWidget);
    expect(find.text('重试播放'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await close(tester);
  });

  for (final size in [const Size(320, 640), const Size(640, 320)]) {
    testWidgets('retry stays reachable with discussion and keyboard at $size', (
      tester,
    ) async {
      final f = await open(tester, size: size, textScale: 1.6);
      await tester.tap(find.byKey(toggle));
      await settle(tester);
      await tester.enterText(find.byKey(input), '继续讨论');
      tester.view.viewInsets = FakeViewPadding(
        bottom: size.height > size.width ? 260 : 180,
      );
      f.platform.fail('直播连接暂时中断，请检查网络后重新连接');
      await settle(tester);
      final retry = find.widgetWithText(FilledButton, '重试播放');
      expect(retry.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(retry).overlaps(tester.getRect(find.byTooltip('横屏观看'))),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(retry);
      await settle(tester);
      expect(f.platform.played, isTrue);
      expect(
        tester.widget<TextField>(find.byKey(input)).controller!.text,
        '继续讨论',
      );
      await close(tester);
    });
  }

  testWidgets(
    'failed fresh source after background shows retry not black',
    (tester) async {
      final f = await open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester);
      expect(f.platform.played, isFalse);
      expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
      f.failStatus = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(f.platform.ready, isTrue);
      expect(f.platform.played, isFalse);
      expect(find.text('重试播放'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
      f.failStatus = false;
      await tester.tap(find.text('重试播放'));
      await settle(tester);
      expect(f.platform.played, isTrue);
      expect(find.byKey(FakeLivePlayback.viewKey), findsOneWidget);
      await close(tester);
    },
  );

  testWidgets(
    'background and calls remove retained native picture immediately',
    (tester) async {
      final f = await open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester);
      expect(f.platform.hasVideo, isTrue); // Simulate a retained native frame.
      expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.byKey(FakeLivePlayback.viewKey), findsOneWidget);
      f.app.calls.phase = CallPhase.ringing;
      // No real call or microphone; only a lifecycle state signal.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      f.app.calls.notifyListeners();
      await settle(tester);
      expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
      expect(find.text('通话或会议期间已暂停直播'), findsOneWidget);
      f.app.calls.phase = CallPhase.idle;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      f.app.calls.notifyListeners();
      await settle(tester);
      expect(find.byKey(FakeLivePlayback.viewKey), findsOneWidget);
      expect(f.platform.created, 1);
      await close(tester);
    },
  );

  testWidgets('temporary transport loss shows reconnecting and recovers', (
    tester,
  ) async {
    final f = await open(tester);
    f.platform.fail('网络连接已中断，请点击重试', recoverable: true);
    await settle(tester, settleAnimations: false);
    expect(controller(tester).reconnecting, isTrue);
    expect(find.text('正在重新连接…'), findsOneWidget);
    expect(find.text('重试播放'), findsNothing);
    expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(f.platform.played, isTrue);
    expect(controller(tester).reconnecting, isFalse);
    expect(find.text('正在重新连接…'), findsNothing);
    expect(find.byKey(FakeLivePlayback.viewKey), findsOneWidget);
    await close(tester);
  });

  testWidgets(
    'user pause cancels reconnect and one manual resume restarts it',
    (tester) async {
      final f = await open(tester);
      f.platform.fail('网络连接已中断，请点击重试', recoverable: true);
      await settle(tester, settleAnimations: false);
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
      expect(controller(tester).wantsPlayback, isFalse);
      expect(controller(tester).reconnecting, isFalse);
      expect(f.platform.played, isFalse);
      expect(f.platform.created, 1);
      expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
      expect(find.text('已暂停直播'), findsOneWidget);
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      expect(f.platform.played, isTrue);
      expect(f.platform.created, 2);
      expect(find.text('重试播放'), findsNothing);
      await close(tester);
    },
  );

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(844, 390),
  ]) {
    testWidgets('discussion keeps picture and draft with keyboard at $size', (
      tester,
    ) async {
      final f = await open(tester, size: size);
      final video = f.platform;
      final docked = find.byKey(panel).evaluate().isNotEmpty;
      final pictureBefore = tester.getSize(find.byKey(FakeLivePlayback.viewKey));
      if (!docked) {
        expect(find.byKey(panel), findsNothing);
        await tester.tap(find.byKey(toggle));
        await settle(tester);
      }
      expect(find.byKey(panel), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(find.textContaining(RegExp(r'18:1[019]')), findsWidgets);
      expect(find.text('说点什么…'), findsOneWidget);
      final picture = tester.getRect(find.byKey(FakeLivePlayback.viewKey));
      final discussion = tester.getRect(find.byKey(panel));
      expect(picture.overlaps(discussion), docked ? isFalse : isTrue);
      if (docked) {
        expect(discussion.top, greaterThanOrEqualTo(picture.bottom - 1));
      }
      expect(picture.height, pictureBefore.height);
      await tester.enterText(find.byKey(input), '收起后继续编辑');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await settle(tester);
      expect(
        tester.getSize(find.byKey(FakeLivePlayback.viewKey)).height,
        greaterThan(30),
      );
      expect(f.platform.played, isTrue);
      expect(tester.takeException(), isNull);
      if (docked) {
        expect(find.byTooltip('收起聊天'), findsNothing);
        tester.view.resetViewInsets();
        await settle(tester);
      } else {
        await tester.tap(find.byTooltip('收起聊天'));
        tester.view.resetViewInsets();
        await settle(tester);
        await tester.tap(find.byKey(toggle));
        await settle(tester);
      }
      expect(
        tester.widget<TextField>(find.byKey(input)).controller!.text,
        '收起后继续编辑',
      );
      expect(controller(tester).playback, same(video));
      expect(f.platform.created, 1);
      expect(f.platform.played, isTrue);
      await close(tester);
    });
  }

  testWidgets('small phone large text remains usable while discussing', (
    tester,
  ) async {
    await open(tester, size: const Size(320, 640), textScale: 1.8);
    await tester.tap(find.byKey(toggle));
    await settle(tester);
    await tester.enterText(find.byKey(input), '大字模式');
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await settle(tester);
    expect(find.byTooltip('发送消息'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('portrait shows room chat under the picture', (tester) async {
    await open(tester);
    expect(find.text('这次的目标很清晰，期待接下来的分享。'), findsOneWidget);
    expect(find.text('已经做好记录了。'), findsOneWidget);
    expect(find.text('收到，大家一起加油！'), findsOneWidget);
    expect(find.text('说点什么…'), findsOneWidget);
    expect(find.byTooltip('收起聊天'), findsNothing);
    final picture = tester.getRect(find.byKey(FakeLivePlayback.viewKey));
    final discussion = tester.getRect(find.byKey(panel));
    expect(picture.height, closeTo(picture.width * 9 / 16, 2));
    expect(discussion.top, greaterThanOrEqualTo(picture.bottom - 1));
    expect(discussion.bottom, lessThan(844));
    await close(tester);
  });

  testWidgets('landscape button keeps the same page', (tester) async {
    final orientations = <String>[];
    await open(tester, size: const Size(390, 844));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            orientations.addAll((call.arguments as List).map((item) => '$item'));
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    expect(find.text('团队协作大会'), findsOneWidget);
    expect(find.text('聊天'), findsOneWidget);
    await tester.tap(find.byTooltip('横屏观看'));
    await settle(tester);
    expect(find.text('团队协作大会'), findsNothing);
    expect(find.text('聊天'), findsNothing);
    expect(find.byTooltip('回到竖屏'), findsNothing);
    expect(find.byTooltip('全屏观看'), findsNothing);
    expect(
      orientations,
      containsAll(const [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]),
    );
    final frame = tester.getRect(find.byKey(FakeLivePlayback.viewKey));
    expect(frame.width, greaterThan(300));
    expect(frame.height, closeTo(frame.width * 9 / 16, 2));
    expect(frame.center.dy, closeTo(844 / 2, 24));
    await tester.tap(find.byKey(const ValueKey('live-landscape-toggle')));
    await settle(tester);
    expect(find.text('聊天'), findsOneWidget);
    expect(find.text('回到竖屏'), findsOneWidget);
    expect(find.byTooltip('回到竖屏'), findsOneWidget);
    expect(tester.getRect(find.byKey(FakeLivePlayback.viewKey)), frame);
    final back = tester.getRect(find.byKey(const ValueKey('live-exit-landscape')));
    expect(back.bottom, lessThanOrEqualTo(844));
    expect(back.height, greaterThan(30));
    tester.view.physicalSize = const Size(844, 390);
    await settle(tester);
    final wide = tester.getRect(find.byKey(FakeLivePlayback.viewKey));
    expect(wide.height, closeTo(390, 8));
    expect(wide.width, closeTo(wide.height * 16 / 9, 8));
    expect(
      tester.getRect(find.byKey(const ValueKey('live-exit-landscape'))).bottom,
      lessThanOrEqualTo(390),
    );
    await tester.tap(find.text('回到竖屏'));
    await settle(tester);
    expect(find.byTooltip('横屏观看'), findsOneWidget);
    expect(find.text('聊天'), findsOneWidget);
    expect(find.text('团队协作大会'), findsOneWidget);
    await close(tester);
    expect(orientations, const [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
      'DeviceOrientation.portraitUp',
    ]);
  });

  testWidgets('a landscape phone keeps the bars and a wide picture', (
    tester,
  ) async {
    await open(tester, size: const Size(844, 390));
    expect(find.text('聊天'), findsOneWidget);
    expect(find.text('团队协作大会'), findsOneWidget);
    final frame = tester.getRect(find.byKey(FakeLivePlayback.viewKey));
    expect(frame.height, closeTo(frame.width * 9 / 16, 2));
    expect(frame.height, lessThan(390));
    expect(frame.top, greaterThan(40));
    await close(tester);
  });

  testWidgets('an active cohost keeps a seat on the picture', (tester) async {
    await open(
      tester,
      speakers: const [
        {'user_id': 'qa02', 'name': 'QA02'},
      ],
    );
    expect(find.text('QA02'), findsOneWidget);
    expect(find.text('连麦中'), findsNothing);
    await close(tester);
  });

  testWidgets('back closes chat and stays on the same watch page', (
    tester,
  ) async {
    final f = await open(tester);
    await tester.tap(find.byTooltip('横屏观看'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('聊天'), findsNothing);
    expect(find.text('团队协作大会'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('横屏观看'), findsOneWidget);
    expect(find.text('聊天'), findsOneWidget);
    expect(find.text('团队协作大会'), findsOneWidget);
    expect(f.platform.created, 1);
    expect(f.platform.played, isTrue);
    await close(tester);
  });

  testWidgets(
    'copy includes safe meeting identity but never playback signature',
    (tester) async {
      await open(tester);
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      expect(find.text('分享'), findsNothing);
      expect(find.text('复制'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('live-invite')));
      await settle(tester);
      await tester.tap(find.text('复制邀请信息'));
      await settle(tester);
      expect(copied, contains('团队协作大会'));
      expect(copied, contains('conference_demo'));
      expect(copied, isNot(contains('https://')));
      expect(copied, isNot(contains('webrtc://')));
      expect(copied, isNot(contains('never-copy-this')));
      expect(find.text('直播邀请已复制'), findsOneWidget);
      await close(tester);
    },
  );

  testWidgets(
    'sharing preserves old invitation protocol and cannot double-open',
    (tester) async {
      final f = await open(tester);
      final created = Completer<String>();
      var creates = 0, sends = 0;
      Map? arguments;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(f.app.im.sdk.channel, (call) async {
            if (call.method == 'createCustomMessage') {
              creates++;
              arguments = call.arguments as Map;
              return created.future;
            }
            if (call.method == 'sendMessage') sends++;
            if (call.method == 'getFriendList' ||
                call.method == 'getJoinedGroupList') {
              return '[]';
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(f.app.im.sdk.channel, null),
      );
      final share = find.byKey(const ValueKey('live-invite'));
      final openInvite = tester.widget<FilledButton>(share).onPressed!;
      openInvite();
      openInvite();
      await settle(tester);
      expect(find.text('分享邀请'), findsOneWidget);
      final inviteAction = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '发送给好友或群'))
          .onPressed!;
      inviteAction();
      inviteAction();
      await settle(tester);
      expect(creates, 1);
      final data = jsonDecode(arguments!['data'] as String) as Map;
      expect(data['protocol'], 'linkx.live.invite.v1');
      expect(data['customType'], 230);
      expect(data['stream_id'], 'conference_demo');
      expect(jsonEncode(data), isNot(contains('signature')));
      created.complete(
        jsonEncode({
          'clientMsgID': 'preview-invitation',
          'contentType': 110,
          'customElem': {'data': arguments!['data']},
        }),
      );
      await settle(tester);
      expect(find.byType(SessionInvitePage), findsOneWidget);
      expect(sends, 0);
      expect(f.platform.played, isTrue);
      expect(f.platform.created, 1);
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(f.platform.played, isTrue);
      await tester.tap(find.byTooltip('播放/暂停'));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('live-invite')));
      await settle(tester);
      await tester.tap(find.text('发送给好友或群'));
      await settle(tester);
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(f.platform.played, isFalse);
      await close(tester);
    },
  );

  testWidgets('details retains ID copy without exposing playback URL', (
    tester,
  ) async {
    final f = await open(tester);
    await tester.tap(find.byTooltip('直播详情'));
    await settle(tester);
    expect(find.text('直播 ID：conference_demo'), findsOneWidget);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.textContaining('webrtc://'), findsNothing);
    expect(find.text('复制直播 ID'), findsOneWidget);
    expect(f.platform.played, isTrue);
    expect(f.platform.created, 1);
    await tester.tap(find.text('关闭'));
    await settle(tester);
    expect(f.platform.played, isTrue);
    expect(f.platform.created, 1);
    await close(tester);
  });

  testWidgets(
    'live directory is a program list with secondary ID and help entries',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final f = WatchFixture(
        streams: [
          {
            'stream_id': 'private-id-a',
            'title': '团队协作大会',
            'creator_name': '张帆',
            'started_at': '2026-10-19 14:00:00',
          },
          {
            'stream_id': 'private-id-b',
            'title': '产品进展分享与现场答疑',
            'creator_name': '林悦',
            'started_at': '2026-10-19 15:30:00',
          },
        ],
      );
      addTearDown(f.app.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('live-center-preview'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: LinkxTheme.light,
            home: LiveCenterPage(app: f.app),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('进入观看'), findsNWidgets(2));
      expect(find.text('张帆'), findsOneWidget);
      expect(find.text('林悦'), findsOneWidget);
      expect(find.textContaining('private-id'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('加载更多'), findsNothing);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('live-center-preview')),
        matchesGoldenFile('goldens/live-center-programs-phone.png'),
      );
      await tester.tap(find.byTooltip('更多直播操作'));
      await settle(tester);
      expect(find.text('通过直播 ID 观看'), findsOneWidget);
      await tester.tap(find.text('通过直播 ID 观看'));
      await settle(tester);
      await tester.enterText(find.byType(TextFormField), 'not a valid id');
      await tester.tap(find.text('确认'));
      await settle(tester);
      expect(find.text('请输入有效直播 ID'), findsOneWidget);
      expect(
        f.business.adapter.requests.every(
          (request) =>
              request.path.endsWith('/list') ||
              request.path.endsWith('/reservations'),
        ),
        isTrue,
      );
      await close(tester);
    },
  );

  for (final action in ['复制邀请信息', '发送给好友或群']) {
    testWidgets('account change while share sheet is open blocks $action', (
      tester,
    ) async {
      final f = await open(tester);
      var creates = 0, copies = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(f.app.im.sdk.channel, (call) async {
        if (call.method == 'createCustomMessage') creates++;
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copies++;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(f.app.im.sdk.channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      await tester.tap(find.byKey(const ValueKey('live-invite')));
      await settle(tester);
      await tester.runAsync(
        () => f.app.vault.save(session(user: 'different-account')),
      );
      await tester.tap(find.text(action));
      await settle(tester);
      expect(creates, 0);
      expect(copies, 0);
      expect(find.text('登录状态已改变，请重新打开邀请'), findsOneWidget);
      expect(find.text('登录状态已改变，请重新进入直播'), findsOneWidget);
      expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await close(tester);
    });
  }

  testWidgets('changed account cannot keep editing or send an old discussion', (
    tester,
  ) async {
    final f = await open(tester);
    await tester.tap(find.byKey(toggle));
    await settle(tester);
    await tester.enterText(find.byKey(input), '原账号的草稿');
    await tester.runAsync(
      () => f.app.vault.save(session(user: 'different-account')),
    );
    await tester.runAsync(() => controller(tester).refresh());
    await settle(tester);
    expect(find.text('登录状态已改变，请重新进入直播'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(input)).readOnly, isTrue);
    final send = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '发送消息',
    );
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    expect(f.sends, 0);
    expect(find.byKey(FakeLivePlayback.viewKey), findsNothing);
    await close(tester);
  });

  testWidgets(
    'account change during invitation creation cannot open a stale picker',
    (tester) async {
      final f = await open(tester);
      final created = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(f.app.im.sdk.channel, (call) async {
            if (call.method == 'createCustomMessage') return created.future;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(f.app.im.sdk.channel, null),
      );
      await tester.tap(find.byKey(const ValueKey('live-invite')));
      await settle(tester);
      await tester.tap(find.text('发送给好友或群'));
      await settle(tester);
      await tester.runAsync(
        () => f.app.vault.save(session(user: 'different-account')),
      );
      created.complete(
        jsonEncode({'clientMsgID': 'stale-invitation', 'contentType': 110}),
      );
      await settle(tester);
      expect(find.byType(SessionInvitePage), findsNothing);
      expect(find.text('登录状态已改变，请重新打开邀请'), findsOneWidget);
      await close(tester);
    },
  );

  testWidgets('sending is single-flight and never clears newer draft', (
    tester,
  ) async {
    final f = await open(tester);
    await tester.tap(find.byKey(toggle));
    await settle(tester);
    final send = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '发送消息',
    );
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    await tester.enterText(find.byKey(input), '第一条讨论');
    await tester.pump();
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    f.pendingSend = Completer<ResponseBody>();
    await tester.runAsync(() async {
      await tester.tap(send);
      await tester.tap(send);
      await Future<void>.delayed(Duration.zero);
    });
    expect(controller(tester).sending, isTrue);
    await tester.pump();
    for (var i = 0; i < 8 && f.sends == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(f.sends, 1);
    await tester.enterText(find.byKey(input), '发送中继续写下一条');
    f.pendingSend!.complete(ok({'id': 100, 'content': '第一条讨论'}));
    await settle(tester);
    expect(
      tester.widget<TextField>(find.byKey(input)).controller!.text,
      '发送中继续写下一条',
    );
    f.pendingSend = null;
    f.failSend = true;
    await tester.runAsync(() async {
      await tester.tap(send);
      await Future<void>.delayed(Duration.zero);
    });
    await settle(tester);
    expect(
      tester.widget<TextField>(find.byKey(input)).controller!.text,
      '发送中继续写下一条',
    );
    await close(tester);
  });

  testWidgets('new discussion badge does not force a reader to jump', (
    tester,
  ) async {
    final f = await open(tester);
    f.rows.addAll(
      List.generate(
        50,
        (index) => {
          'id': index + 4,
          'user_id': 'member',
          'user_name': '参会者',
          'content': '讨论 ${index + 4}',
        },
      ),
    );
    await tester.runAsync(() => controller(tester).refreshChat());
    await tester.tap(find.byKey(toggle));
    await settle(tester);
    final list = tester.widget<ListView>(find.byType(ListView));
    list.controller!.jumpTo(300);
    await tester.pump();
    f.rows.add({'id': 60, 'content': '一条新讨论'});
    await tester.runAsync(() => controller(tester).refreshChat());
    await settle(tester);
    expect(find.text('1 条新消息'), findsOneWidget);
    expect(list.controller!.offset, greaterThan(200));
    await tester.tap(find.text('1 条新消息'));
    await settle(tester);
    expect(list.controller!.offset, 0);
    await close(tester);
  });

  for (final preview in [
    ('phone', const Size(390, 844), false),
    ('phone-discussion', const Size(390, 844), true),
    ('landscape-discussion', const Size(844, 390), true),
    ('small-discussion', const Size(320, 640), true),
  ]) {
    testWidgets('live watch ${preview.$1} fixture preview', (tester) async {
      await open(tester, size: preview.$2);
      if (preview.$3) {
        await tester.tap(find.byKey(toggle));
        await settle(tester);
      }
      expect(find.byKey(const ValueKey('live-cohost')), findsOneWidget);
      expect(
        find.text(preview.$2.width >= 720 ? '申请连麦' : '连麦'),
        findsOneWidget,
      );
      expect(find.text('邀请'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('live-watch-preview')),
        matchesGoldenFile('goldens/live-watch-${preview.$1}.png'),
      );
      await close(tester);
    });
  }
}
