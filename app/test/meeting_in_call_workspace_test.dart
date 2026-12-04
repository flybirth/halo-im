import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/calls/hybrid_call_media.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/meetings/meeting_controller.dart';
import 'package:linkx_flutter/meetings/meeting_float.dart';
import 'package:linkx_flutter/ui/in_app_float.dart';
import 'package:linkx_flutter/ui/meeting_in_call_workspace.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';
import 'package:linkx_flutter/ui/native_media_view.dart';

import 'support/fakes.dart';

class _UiMedia extends HybridCallMedia {
  _UiMedia() {
    provider = 'livekit';
  }
  @override
  Future<void> disconnect() async {}
}

class _UiMeeting extends MeetingController {
  _UiMeeting(ApiFixture fixture, _UiMedia media)
    : super(
        api: fixture.api,
        userId: 'self',
        media: media,
        initial: {
          'meeting_id': 'm',
          'meeting_code': '123456',
          'title': '产品交流会',
          'media_provider': 'livekit',
        },
      ) {
    connected = true;
    camera = true;
    participants = [
      {'user_id': 'self', 'nickname': '我'},
      {'user_id': 'host', 'nickname': '林晓', 'role': 'host'},
    ];
  }
  int connects = 0, muteTaps = 0, cameraTaps = 0;
  @override
  Future<void> connect({required bool video}) async {
    connects++;
  }

  @override
  Future<void> leave() async {}
  @override
  void toggleMute() {
    muteTaps++;
    muted = !muted;
    notifyListeners();
  }

  @override
  void toggleCamera() {
    cameraTaps++;
    camera = !camera;
    notifyListeners();
  }
}

class StageProbe extends StatefulWidget {
  const StageProbe({super.key});
  static int starts = 0, stops = 0;
  @override
  State<StageProbe> createState() => _StageProbeState();
}

class _StageProbeState extends State<StageProbe> {
  @override
  void initState() {
    super.initState();
    StageProbe.starts++;
  }

  @override
  void dispose() {
    StageProbe.stops++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFF10151D),
    child: LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (constraints.maxHeight > 130) ...[
                    const CircleAvatar(
                      radius: 40,
                      backgroundColor: Color(0xFF343E4C),
                      child: Text(
                        '林',
                        style: TextStyle(fontSize: 30, color: Colors.white),
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                  const Text(
                    '林晓 · 主持人',
                    style: TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ],
              ),
            ),
          ),
          if (constraints.maxHeight > 100)
            const Positioned(
              right: 12,
              top: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFF222A35),
                  borderRadius: BorderRadius.all(Radius.circular(4)),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Text(
                    '我 · 视频已开启',
                    style: TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ),
              ),
            ),
          const Positioned(
            left: 12,
            bottom: 10,
            child: Icon(Icons.mic, color: Color(0xFF4CD6A0), size: 18),
          ),
        ],
      ),
    ),
  );
}

class MeetingHarness extends StatefulWidget {
  const MeetingHarness({super.key, this.onSend});
  final Future<void> Function(String)? onSend;
  @override
  State<MeetingHarness> createState() => MeetingHarnessState();
}

class MeetingHarnessState extends State<MeetingHarness> {
  final workspace = GlobalKey<MeetingInCallWorkspaceState>();
  List<Json> messages = [
    {
      'id': 1,
      'user_id': 'host',
      'user_name': '林晓',
      'content': '大家晚上好，今天一起过一下最新进展。',
    },
    {'id': 2, 'user_id': 'self', 'user_name': '我', 'content': '好的，画面和声音都很清晰。'},
    {'id': 3, 'user_id': 'host', 'user_name': '林晓', 'content': '有问题可以直接在这里讨论。'},
  ];
  bool muted = false, camera = true, ended = false;
  int sends = 0;
  void receive(Json message) => setState(
    () => messages = [
      ...messages.where((row) => row['id'] != message['id']),
      message,
    ],
  );
  void endMeeting() => setState(() => ended = true);
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF10151D),
    appBar: AppBar(
      backgroundColor: const Color(0xFF141A22),
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      title: Text(
        '产品交流会',
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(color: Colors.white),
      ),
      actions: const [
        Padding(padding: EdgeInsets.all(16), child: Icon(Icons.more_horiz)),
      ],
    ),
    body: MeetingInCallWorkspace(
      key: workspace,
      stage: const StageProbe(key: ValueKey('stage-probe')),
      messages: messages,
      userId: 'self',
      ended: ended,
      onSend: (text) async {
        sends++;
        await widget.onSend?.call(text);
      },
      controls: (open, unread, toggle) => ColoredBox(
        color: const Color(0xFF141A22),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              MeetingControlButton(
                label: muted ? '取消静音' : '静音',
                icon: muted ? Icons.mic_off : Icons.mic,
                selected: muted,
                onPressed: () => setState(() => muted = !muted),
              ),
              MeetingControlButton(
                label: camera ? '关闭视频' : '开启视频',
                icon: camera ? Icons.videocam : Icons.videocam_off,
                onPressed: () => setState(() => camera = !camera),
              ),
              MeetingControlButton(
                label: '讨论',
                icon: Icons.chat_bubble_outline,
                selected: open,
                unread: unread,
                onPressed: toggle,
              ),
              MeetingControlButton(
                label: '成员',
                icon: Icons.people_outline,
                onPressed: () {},
              ),
              MeetingControlButton(
                label: '离开',
                icon: Icons.call_end,
                destructive: true,
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    for (final font in {
      'Geist Sans': 'Geist.ttf',
      'Noto Sans SC': 'NotoSansSC.ttf',
      'Chakra Petch': 'ChakraPetch-Medium.ttf',
    }.entries) {
      await (FontLoader(
        font.key,
      )..addFont(rootBundle.load('assets/fonts/${font.value}'))).load();
    }
  });
  setUp(() {
    StageProbe.starts = 0;
    StageProbe.stops = 0;
  });
  Future<MeetingHarnessState> mount(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    bool reducedMotion = false,
    Future<void> Function(String)? send,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final key = GlobalKey<MeetingHarnessState>();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('meeting-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: reducedMotion,
            ),
            child: child!,
          ),
          home: MeetingHarness(key: key, onSend: send),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return key.currentState!;
  }

  testWidgets(
    'discussion keeps the same stage instance and usable media controls',
    (tester) async {
      final state = await mount(tester);
      final element = tester.element(find.byType(StageProbe));
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      expect(find.text('会中讨论'), findsOneWidget);
      expect(tester.element(find.byType(StageProbe)), same(element));
      expect(tester.getSize(find.byType(StageProbe)).height, greaterThan(100));
      await tester.tap(find.byTooltip('静音'));
      await tester.tap(find.byTooltip('关闭视频'));
      await tester.pump();
      expect(state.muted, isTrue);
      expect(state.camera, isFalse);
      expect(StageProbe.starts, 1);
      expect(StageProbe.stops, 0);
      await tester.tap(find.byTooltip('收起讨论'));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(StageProbe)), same(element));
      expect(find.byType(SegmentedButton<int>), findsNothing);
    },
  );

  testWidgets(
    'new discussion badge excludes self and repeated snapshot; opening marks read',
    (tester) async {
      final state = await mount(tester);
      state.receive({
        'id': 4,
        'user_id': 'host',
        'user_name': '林晓',
        'content': '新消息',
      });
      await tester.pump();
      final action = tester.widget<MeetingControlButton>(
        find.widgetWithText(MeetingControlButton, '讨论'),
      );
      expect(action.unread, 1);
      state.receive({'id': 4, 'user_id': 'host', 'content': '重复快照'});
      state.receive({'id': 5, 'user_id': 'self', 'content': '自己的消息'});
      await tester.pump();
      expect(
        tester
            .widget<MeetingControlButton>(
              find.widgetWithText(MeetingControlButton, '讨论'),
            )
            .unread,
        1,
      );
      await tester.tap(find.byTooltip('讨论'));
      await tester.pump();
      expect(
        tester
            .widget<MeetingControlButton>(
              find.widgetWithText(MeetingControlButton, '讨论'),
            )
            .unread,
        0,
      );
    },
  );

  testWidgets(
    'portrait drag resizes without replacing stage and remembers size',
    (tester) async {
      await mount(tester);
      final stage = tester.element(find.byType(StageProbe));
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('meeting-discussion-position'));
      final handle = find.byKey(const ValueKey('meeting-discussion-resize'));
      final before = tester.getSize(panel).height;
      expect(tester.getSize(handle).height, greaterThanOrEqualTo(44));
      await tester.drag(handle, const Offset(0, -120));
      await tester.pumpAndSettle();
      final expanded = tester.getSize(panel).height;
      expect(expanded, greaterThan(before + 80));
      expect(
        tester.getSize(find.byType(StageProbe)).height,
        greaterThanOrEqualTo(96),
      );
      expect(tester.element(find.byType(StageProbe)), same(stage));
      await expectLater(
        find.byKey(const ValueKey('meeting-preview')),
        matchesGoldenFile('goldens/meeting-discussion-expanded.png'),
      );
      await tester.tap(find.byTooltip('收起讨论'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, expanded);
      expect(StageProbe.starts, 1);
      expect(StageProbe.stops, 0);
    },
  );

  testWidgets('dragging panel down dismisses but retains unsent draft', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byTooltip('讨论'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('meeting-discussion-input')),
      '拖动也保留草稿',
    );
    await tester.drag(
      find.byKey(const ValueKey('meeting-discussion-resize')),
      const Offset(0, 600),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('meeting-discussion-position')),
      findsNothing,
    );
    await tester.tap(find.byTooltip('讨论'));
    await tester.pumpAndSettle();
    expect(find.text('拖动也保留草稿'), findsOneWidget);
    expect(StageProbe.starts, 1);
  });

  testWidgets(
    'opening animates geometry only; reduced motion changes immediately',
    (tester) async {
      await mount(tester);
      final stage = tester.element(find.byType(StageProbe));
      final initial = tester.getSize(find.byType(StageProbe)).height;
      await tester.tap(find.byTooltip('讨论'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final intermediate = tester.getSize(find.byType(StageProbe)).height;
      await tester.pumpAndSettle();
      final complete = tester.getSize(find.byType(StageProbe)).height;
      expect(intermediate, lessThan(initial));
      expect(intermediate, greaterThan(complete));
      expect(tester.element(find.byType(StageProbe)), same(stage));
      await mount(tester, reducedMotion: true);
      await tester.tap(find.byTooltip('讨论'));
      await tester.pump();
      final transition = tester.widget<TweenAnimationBuilder<double>>(
        find.byKey(const ValueKey('meeting-discussion-transition')),
      );
      expect(transition.duration, Duration.zero);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(StageProbe)).height, complete);
    },
  );

  testWidgets(
    'resize handle supports accessibility actions and all controls have touch targets',
    (tester) async {
      await mount(tester, size: const Size(320, 568), scale: 2);
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      final handle = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == '调整讨论高度',
      );
      final semantics = tester.widget<Semantics>(handle);
      final panel = find.byKey(const ValueKey('meeting-discussion-position'));
      final before = tester.getSize(panel).height;
      semantics.properties.onIncrease!();
      await tester.pump();
      expect(tester.getSize(panel).height, greaterThan(before));
      for (final label in ['静音', '关闭视频', '讨论', '成员', '离开', '收起讨论', '发送讨论']) {
        final size = tester.getSize(find.byTooltip(label));
        expect(size.width, greaterThanOrEqualTo(44), reason: label);
        expect(size.height, greaterThanOrEqualTo(44), reason: label);
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(StageProbe)).height, greaterThan(50));
    },
  );

  testWidgets(
    'draft survives closing; blank/double sends prevented and failure keeps text',
    (tester) async {
      final pending = Completer<void>();
      final state = await mount(tester, send: (_) => pending.future);
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '发送讨论',
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const ValueKey('meeting-discussion-input')),
        '还没发出的讨论',
      );
      state.workspace.currentState!.closeDiscussion();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      expect(find.text('还没发出的讨论'), findsOneWidget);
      await tester.tap(find.byTooltip('发送讨论'));
      await tester.pump();
      await tester.tap(find.byTooltip('正在发送'));
      expect(state.sends, 1);
      pending.completeError(const ApiError('网络连接失败，请稍后重试'));
      await tester.pumpAndSettle();
      expect(find.text('还没发出的讨论'), findsOneWidget);
      expect(find.text('网络连接失败，请稍后重试'), findsOneWidget);
    },
  );

  testWidgets(
    'late send completion never clears a newer draft or calls disposed state',
    (tester) async {
      final pending = Completer<void>();
      final state = await mount(tester, send: (_) => pending.future);
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('meeting-discussion-input')),
        '第一条',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('发送讨论'));
      await tester.pump();
      expect(state.sends, 1);
      await tester.enterText(
        find.byKey(const ValueKey('meeting-discussion-input')),
        '新的草稿',
      );
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('新的草稿'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'small phone keyboard leaves video and controls visible without overflow',
    (tester) async {
      await mount(tester, size: const Size(320, 640));
      final element = tester.element(find.byType(StageProbe));
      await tester.tap(find.byTooltip('讨论'));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('meeting-discussion-input')),
        '边看边讨论',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(StageProbe)).height, greaterThan(50));
      expect(tester.element(find.byType(StageProbe)), same(element));
      expect(
        tester.getBottomLeft(find.byTooltip('静音')).dy,
        lessThanOrEqualTo(400),
      );
      await expectLater(
        find.byKey(const ValueKey('meeting-preview')),
        matchesGoldenFile('goldens/meeting-discussion-small-keyboard.png'),
      );
    },
  );

  testWidgets('landscape places discussion beside the same video stage', (
    tester,
  ) async {
    await mount(tester);
    final element = tester.element(find.byType(StageProbe));
    await tester.tap(find.byTooltip('讨论'));
    await tester.pump();
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.element(find.byType(StageProbe)), same(element));
    final stage = tester.getRect(find.byType(StageProbe));
    final panel = tester.getRect(
      find.byKey(const ValueKey('meeting-discussion-position')),
    );
    expect(stage.right, lessThanOrEqualTo(panel.left));
    expect(stage.height, greaterThan(200));
    await expectLater(
      find.byKey(const ValueKey('meeting-preview')),
      matchesGoldenFile('goldens/meeting-discussion-landscape.png'),
    );
  });

  testWidgets(
    'large text and ended meeting keep controls readable and composer disabled',
    (tester) async {
      final state = await mount(tester, size: const Size(320, 568), scale: 1.6);
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      state.endMeeting();
      await tester.pump();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('meeting-discussion-input')),
            )
            .enabled,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'actual meeting page keeps NativeMediaView while discussion and keyboard change',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final fixture = ApiFixture((_) => ok());
      await fixture.vault.save(session(user: 'self'));
      final media = _UiMedia();
      final room = _UiMeeting(fixture, media);
      final im = OpenImService(fixture.origins, 2);
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: MeetingRoomPage(
            app: app,
            room: room,
            media: media,
            video: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final video = tester.element(find.byType(NativeMediaView));
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('meeting-discussion-resize')),
        const Offset(0, -80),
      );
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(NativeMediaView)), same(video));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(NativeMediaView)), same(video));
      expect(room.connects, 1);
      expect(find.byType(SegmentedButton<int>), findsNothing);
      await tester.tap(find.byTooltip('静音'));
      await tester.pump();
      expect(room.muteTaps, 1);
      await tester.tap(find.byTooltip('关闭视频'));
      await tester.pump();
      expect(room.cameraTaps, 1);
      expect(tester.takeException(), isNull);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('meeting-discussion-position')),
        findsNothing,
      );
      expect(find.byType(AlertDialog), findsNothing);
      final leaveAction = tester
          .widget<MeetingControlButton>(
            find.widgetWithText(MeetingControlButton, '离开'),
          )
          .onPressed!;
      leaveAction();
      leaveAction();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(room.connects, 1);
      await tester.pumpWidget(const SizedBox());
      room.dispose();
      media.dispose();
      im.dispose();
      await tester.pump();
    },
  );

  testWidgets('leave dialog takes native video off until it closes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    await fixture.vault.save(session(user: 'self'));
    final media = _UiMedia();
    final room = _UiMeeting(fixture, media)..screens.add('host');
    final im = OpenImService(fixture.origins, 2);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: MeetingRoomPage(app: app, room: room, media: media, video: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NativeMediaView), findsWidgets);
    tester
        .widget<MeetingControlButton>(
          find.widgetWithText(MeetingControlButton, '离开'),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('离开会议'), findsOneWidget);
    expect(find.byType(NativeMediaView), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(NativeMediaView), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    room.dispose();
    media.dispose();
    im.dispose();
    await tester.pump();
  });

  testWidgets('meeting shrinks into the app and comes back without reconnecting', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    await fixture.vault.save(session(user: 'self'));
    final media = _UiMedia();
    final room = _UiMeeting(fixture, media);
    final im = OpenImService(fixture.origins, 2);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    final float = MeetingFloat(room: room, media: media, video: true);
    float.pageBuilder = (_) {
      final resume = float.opened;
      float.opened = true;
      return MeetingRoomPage(
        app: app,
        room: room,
        media: media,
        video: true,
        resume: resume,
      );
    };
    float.present = () => presentMeeting(app);
    app.holdMeeting(float);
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
    unawaited(presentMeeting(app));
    await tester.pumpAndSettle();
    expect(room.connects, 1);
    expect(find.byType(MeetingRoomPage), findsOneWidget);
    await tester.tap(find.byTooltip('收起会议'));
    await tester.pumpAndSettle();
    expect(find.text('聊天还在'), findsOneWidget);
    expect(find.text('返回会议'), findsOneWidget);
    expect(find.byType(MeetingRoomPage), findsNothing);
    expect(float.minimized, isTrue);
    expect(float.done.isCompleted, isFalse);
    expect(room.connects, 1);
    await tester.tap(find.text('返回会议'));
    await tester.pumpAndSettle();
    expect(find.byType(MeetingRoomPage), findsOneWidget);
    expect(room.connects, 1);
    expect(float.minimized, isFalse);
    await tester.pumpWidget(const SizedBox());
    room.dispose();
    media.dispose();
    im.dispose();
    await tester.pump();
  });

  testWidgets('returning from the float during the iOS shrink keeps the meeting', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture((_) => ok());
    await fixture.vault.save(session(user: 'self'));
    final media = _UiMedia();
    final room = _UiMeeting(fixture, media);
    final im = OpenImService(fixture.origins, 2);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    final float = MeetingFloat(room: room, media: media, video: true);
    float.pageBuilder = (_) {
      final resume = float.opened;
      float.opened = true;
      return MeetingRoomPage(
        app: app,
        room: room,
        media: media,
        video: true,
        resume: resume,
      );
    };
    float.present = () => presentMeeting(app);
    app.holdMeeting(float);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: app.navigatorKey,
        theme: LinkxTheme.light.copyWith(platform: TargetPlatform.iOS),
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
    unawaited(presentMeeting(app));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起会议'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('返回会议'), findsOneWidget);
    expect(float.minimized, isTrue);
    expect(float.closed, isFalse);
    await tester.tap(find.text('返回会议'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(float.closed, isFalse);
    expect(float.minimized, isFalse);
    expect(find.byType(MeetingRoomPage), findsOneWidget);
    expect(find.text('聊天还在'), findsNothing);
    expect(room.connects, 1);
    // iOS can still pop the restored page. That must bring the float back,
    // not end the meeting.
    app.navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(float.closed, isFalse);
    expect(find.text('返回会议'), findsOneWidget);
    expect(find.byType(MeetingRoomPage), findsNothing);
    expect(room.connects, 1);
    await tester.tap(find.text('返回会议'));
    await tester.pumpAndSettle();
    expect(float.closed, isFalse);
    expect(float.minimized, isFalse);
    expect(find.byType(MeetingRoomPage), findsOneWidget);
    expect(room.connects, 1);
    await tester.pumpWidget(const SizedBox());
    room.dispose();
    media.dispose();
    im.dispose();
    await tester.pump();
  });

  testWidgets(
    'reading older messages preserves scroll and offers new-message jump',
    (tester) async {
      final state = await mount(tester);
      for (var id = 4; id <= 30; id++) {
        state.receive({
          'id': id,
          'user_id': 'host',
          'user_name': '林晓',
          'content': '讨论内容 $id',
        });
      }
      await tester.pump();
      await tester.tap(find.byTooltip('讨论'));
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('meeting-discussion-list'));
      await tester.drag(list, const Offset(0, 250));
      await tester.pumpAndSettle();
      final controller = tester.widget<ListView>(list).controller!;
      final offset = controller.offset;
      expect(offset, greaterThan(40));
      state.receive({
        'id': 31,
        'user_id': 'host',
        'user_name': '林晓',
        'content': '刚刚的新消息',
      });
      await tester.pump();
      expect(controller.offset, offset);
      expect(find.text('1 条新讨论'), findsOneWidget);
      await tester.tap(find.text('1 条新讨论'));
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      expect(find.text('刚刚的新消息'), findsOneWidget);
    },
  );

  testWidgets('unmount during send safely ignores late failure', (
    tester,
  ) async {
    final pending = Completer<void>();
    final state = await mount(tester, send: (_) => pending.future);
    await tester.tap(find.byTooltip('讨论'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('meeting-discussion-input')),
      '待发送',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('发送讨论'));
    await tester.pump();
    expect(state.sends, 1);
    await tester.pumpWidget(const SizedBox());
    pending.completeError(const ApiError('连接中断'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
