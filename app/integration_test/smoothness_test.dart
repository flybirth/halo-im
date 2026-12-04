// Offline, deterministic rendering benchmark. This is NOT a production login,
// backend latency test, native call test or a real-device acceptance result.
// Run in profile mode with test_driver/integration_test.dart. Do not pass the
// production routing dart-define file: all business HTTP uses FakeAdapter and
// all OpenIM method calls are intercepted before reaching the native SDK.
import 'dart:convert';
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_page.dart';
import 'package:linkx_flutter/ui/contacts_page.dart';
import 'package:linkx_flutter/ui/inbox_page.dart';

import '../test/support/fakes.dart';

const _conversationCount = 1000;
const _contactCount = 800;
const _messageCount = 120;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('offline list, tab and chat interaction frame timings', (
    tester,
  ) async {
    final unexpectedNativeCalls = <String>[];
    final nativeCallCounts = <String, int>{};
    final fixture = ApiFixture(
      (options) => throw StateError(
        'Unexpected business HTTP in offline fixture: ${options.method} ${options.path}',
      ),
    )..vault.session = session(user: 'perf-self');
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'perf-self'
      ..connection = '已连接'
      ..hasMore = false
      ..conversations = List.generate(
        _conversationCount,
        (index) => ConversationInfo(
          conversationID: 'perf-conversation-$index',
          conversationType: 1,
          userID: 'perf-peer-$index',
          showName: '性能测试联系人 ${index.toString().padLeft(4, '0')}',
          unreadCount: index % 7 == 0 ? index % 99 : 0,
          isPinned: index < 2,
          latestMsgSendTime: 1792367400000 - index * 60000,
          latestMsg: Message(
            contentType: 101,
            textElem: TextElem(content: '离线测试消息：确认列表滚动与布局，不会发送给任何用户。'),
          ),
        ),
      );
    // These controllers are deliberately NOT initialized/authenticated. Their
    // push/call coordinators remain lazy and no real session is read from disk.
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
      nativeCallCounts.update(
        call.method,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      switch (call.method) {
        case 'getFriendList':
          return jsonEncode(
            List.generate(
              _contactCount,
              (index) => {
                'userID': 'perf-contact-$index',
                'nickname': '离线好友 ${index.toString().padLeft(4, '0')}',
              },
            ),
          );
        case 'getJoinedGroupList':
          return '[]';
        case 'getAdvancedHistoryMessageList':
          // A deliberately large local history snapshot stresses rendering;
          // network pagination semantics are covered by unit contract tests.
          return jsonEncode({
            'errCode': 0,
            'isEnd': true,
            'messageList': List.generate(
              _messageCount,
              (index) => {
                'clientMsgID': 'perf-message-$index',
                'contentType': 101,
                'status': 2,
                'isRead': true,
                'sendID': index.isEven ? 'perf-peer-0' : 'perf-self',
                'recvID': index.isEven ? 'perf-self' : 'perf-peer-0',
                'senderNickname': index.isEven ? '离线联系人' : '我',
                'sendTime': 1792367400000 + index * 60000,
                'textElem': {
                  'content': index % 3 == 0
                      ? '离线消息 $index：这是一条较长的本地测试消息，覆盖中文换行和不同气泡高度。'
                      : '离线消息 $index：收到，稍后确认。',
                },
              },
            ),
          });
        case 'markConversationMessageAsRead':
        case 'setConversationDraft':
          return null; // Local interception only, never reaches an SDK/server.
        default:
          unexpectedNativeCalls.add(call.method);
          throw StateError('Unexpected native SDK call: ${call.method}');
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: LinkxTheme.light,
        home: _OfflineHarness(app: app),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('性能测试联系人 0000'), findsOneWidget);

    binding.reportData = {
      'fixture': {
        'offline': true,
        'profile_mode': kProfileMode,
        'conversation_count': _conversationCount,
        'contact_count': _contactCount,
        'history_snapshot_message_count': _messageCount,
        'physical_size': '${tester.view.physicalSize}',
        'device_pixel_ratio': tester.view.devicePixelRatio,
        'display_refresh_rate_hz': tester.view.display.refreshRate,
        'label': const String.fromEnvironment(
          'LINKX_PERF_LABEL',
          defaultValue: 'offline-profile',
        ),
        'limitations': [
          'Isolated two-tab shell using unmodified product InboxPage, ContactsPage and ChatPage; not the full authenticated HomePage.',
          'No network, server latency, push, voice/video, media decoding or real-account traffic.',
          'Text-only local fixtures; frame timings depend on the device/GPU. Emulator timings do not establish real-phone FPS.',
          'Keyboard opens through the native IME when available; text is injected through the controller, not an end-to-end keyboard typing benchmark.',
          'The 16.67ms threshold is a 60Hz reference, not a product acceptance gate.',
        ],
      },
    };

    Future<void> trace(String name, Future<void> Function() action) async {
      // Flush engine frame batches before installing the per-scenario watcher.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final timings = <FrameTiming>[];
      void record(List<FrameTiming> frames) => timings.addAll(frames);
      binding.addTimingsCallback(record);
      try {
        await binding.traceAction(action, reportKey: '${name}_timeline');
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      } finally {
        binding.removeTimingsCallback(record);
      }
      expect(
        timings,
        isNotEmpty,
        reason: '$name must produce measured engine frames',
      );
      binding.reportData!['${name}_frames'] = _summarize(timings);
    }

    // One warm-up scroll precedes recording to separate initial font/layout
    // startup cost from repeated interaction. Cold launch is not measured here.
    final inboxScroll = find
        .descendant(
          of: find.byType(InboxPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.fling(inboxScroll, const Offset(0, -300), 800);
    await tester.pumpAndSettle();
    tester.state<ScrollableState>(inboxScroll).position.jumpTo(0);
    await tester.pumpAndSettle();

    await trace('inbox_scroll', () async {
      for (var iteration = 0; iteration < 8; iteration++) {
        await tester.fling(
          inboxScroll,
          Offset(0, iteration < 4 ? -550 : 550),
          1400,
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
      }
    });
    tester.state<ScrollableState>(inboxScroll).position.jumpTo(0);
    await tester.pumpAndSettle();

    await trace('tab_switch', () async {
      for (var iteration = 0; iteration < 5; iteration++) {
        await tester.tap(find.byKey(const ValueKey('perf-tab-contacts')));
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(find.text('好友 $_contactCount'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('perf-tab-inbox')));
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
      }
    });

    await trace('chat_open_scroll_keyboard', () async {
      await tester.tap(find.text('性能测试联系人 0000'));
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(find.byType(ChatPage), findsOneWidget);
      final chatScroll = find
          .descendant(
            of: find.byType(ChatPage),
            matching: find.byType(ListView),
          )
          .first;
      for (var iteration = 0; iteration < 6; iteration++) {
        await tester.fling(
          chatScroll,
          Offset(0, iteration < 3 ? 480 : -480),
          1200,
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
      }
      final composer = find.descendant(
        of: find.byType(ChatPage),
        matching: find.byType(TextField),
      );
      await tester.tap(composer);
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      // Native IME may take an extra frame/window-inset update to appear.
      await tester.pump(const Duration(milliseconds: 400));
      final keyboardInset = tester.view.viewInsets.bottom;
      binding.reportData!['keyboard'] = {
        'observed_bottom_inset_physical_px': keyboardInset,
        'native_keyboard_observed': keyboardInset > 0,
      };
      // Profile runs use the real IME, not flutter_test's registered text-input
      // mock. Inject the isolated draft explicitly rather than sending text to
      // a mock input client that is not connected on this device.
      final input = tester.widget<TextField>(composer).controller!;
      input.value = const TextEditingValue(
        text: '离线输入体验测试，不会发送。',
        selection: TextSelection.collapsed(offset: 14),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(find.byTooltip('发送'), findsOneWidget);
      // Clear draft; never tap Send and never choose a media/call action.
      input.clear();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      await tester.tap(find.byTooltip('关闭附件面板'));
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      await tester.pageBack();
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
    });

    binding.reportData!['safety'] = {
      'business_http_requests': fixture.adapter.requests.length,
      'native_calls_mocked': nativeCallCounts,
      'unexpected_native_calls': unexpectedNativeCalls,
      'messages_sent': 0,
    };
    expect(fixture.adapter.requests, isEmpty);
    expect(unexpectedNativeCalls, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}

Map<String, dynamic> _summarize(List<FrameTiming> timings) {
  final builds =
      timings.map((frame) => frame.buildDuration.inMicroseconds / 1000).toList()
        ..sort();
  final rasters =
      timings
          .map((frame) => frame.rasterDuration.inMicroseconds / 1000)
          .toList()
        ..sort();
  Map<String, dynamic> stats(List<double> values) => {
    'average_ms': values.reduce((a, b) => a + b) / values.length,
    'p50_ms': values[((values.length - 1) * .50).round()],
    'p95_ms': values[((values.length - 1) * .95).round()],
    'p99_ms': values[((values.length - 1) * .99).round()],
    'worst_ms': values.last,
    'over_16_67_ms': values.where((value) => value > 16.67).length,
  };
  return {
    'frame_count': timings.length,
    'build': stats(builds),
    'raster': stats(rasters),
    'frames': [
      for (final frame in timings)
        {
          'build_us': frame.buildDuration.inMicroseconds,
          'raster_us': frame.rasterDuration.inMicroseconds,
          'total_span_us': frame.totalSpan.inMicroseconds,
        },
    ],
  };
}

class _OfflineHarness extends StatefulWidget {
  const _OfflineHarness({required this.app});
  final AppController app;
  @override
  State<_OfflineHarness> createState() => _OfflineHarnessState();
}

class _OfflineHarnessState extends State<_OfflineHarness> {
  int selected = 0;
  final visited = <int>{0};
  late final pages = [
    InboxPage(app: widget.app),
    ContactsPage(app: widget.app),
  ];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(selected == 0 ? '消息 · 离线性能测试' : '通讯录 · 离线性能测试')),
    body: Stack(
      children: [
        for (final index in visited)
          Offstage(
            offstage: index != selected,
            child: TickerMode(enabled: index == selected, child: pages[index]),
          ),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: selected,
      onDestinationSelected: (index) => setState(() {
        visited.add(index);
        selected = index;
      }),
      destinations: const [
        NavigationDestination(
          key: ValueKey('perf-tab-inbox'),
          icon: Icon(Icons.chat_bubble_outline_rounded),
          label: '消息',
        ),
        NavigationDestination(
          key: ValueKey('perf-tab-contacts'),
          icon: Icon(Icons.people_outline_rounded),
          label: '通讯录',
        ),
      ],
    ),
  );
}
