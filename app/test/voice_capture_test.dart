import 'dart:async';
import 'dart:ui' show ViewFocusEvent, ViewFocusState, ViewFocusDirection;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/voice_capture.dart';

class FakeCapture implements VoiceCaptureBackend {
  final levels = StreamController<double>.broadcast();
  Completer<bool>? permission;
  Completer<void>? startGate;
  Completer<String?>? stopGate;
  bool allowed = true;
  int permissionCalls = 0, starts = 0, stops = 0, cancels = 0, disposals = 0;
  final discarded = <String>[];
  @override
  Stream<double> get amplitudes => levels.stream;
  @override
  Future<bool> requestPermission() async {
    permissionCalls++;
    return permission?.future ?? allowed;
  }

  @override
  Future<void> start(String userId) async {
    starts++;
    await startGate?.future;
  }

  @override
  Future<String?> stop() async {
    stops++;
    return stopGate?.future ?? '/local/voice-123.m4a';
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> discard(String path) async {
    discarded.add(path);
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await levels.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeCapture capture;
  late DateTime now;
  late List<VoiceRecording> sent;
  late List<bool> activity;
  late ValueNotifier<bool> enabled;
  final hold = find.byKey(const ValueKey('voice-hold-button'));

  setUp(() {
    capture = FakeCapture();
    now = DateTime(2026, 10, 19);
    sent = [];
    activity = [];
    enabled = ValueNotifier(true);
  });

  Future<void> mount(
    WidgetTester tester, {
    Future<void> Function()? beforeStart,
    Future<void> Function(VoiceRecording)? onRecorded,
    bool accessible = false,
    double width = 212,
    double textScale = 1,
    GlobalKey<NavigatorState>? navigator,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        debugShowCheckedModeBanner: false,
        navigatorKey: navigator,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: width,
                child: RepaintBoundary(
                  key: const ValueKey('capture-golden'),
                  child: MediaQuery(
                    data: MediaQueryData(
                      accessibleNavigation: accessible,
                      textScaler: TextScaler.linear(textScale),
                    ),
                    child: ValueListenableBuilder<bool>(
                      valueListenable: enabled,
                      builder: (_, value, _) => VoiceCapture(
                        userId: 'capture-test',
                        backend: capture,
                        now: () => now,
                        enabled: value,
                        beforeStart: beforeStart ?? () async {},
                        onRecorded:
                            onRecorded ??
                            (recording) async {
                              sent.add(recording);
                            },
                        onActiveChanged: activity.add,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<TestGesture> start(WidgetTester tester) async {
    final gesture = await tester.startGesture(tester.getCenter(hold));
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pump();
    return gesture;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  testWidgets('does not request permission on mount or a brief tap', (
    tester,
  ) async {
    await mount(tester);
    expect(capture.permissionCalls, 0);
    await tester.tap(hold);
    await tester.pump(const Duration(milliseconds: 200));
    expect(capture.permissionCalls, 0);
    expect(tester.getSize(hold).height, greaterThanOrEqualTo(48));
    await close(tester);
  });

  testWidgets('failed platform haptics never abort recording or cancellation', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          throw PlatformException(code: 'haptics_unavailable');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await mount(tester);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 2));
    await gesture.moveBy(const Offset(0, -70));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(sent, isEmpty);
    expect(capture.cancels, 1);
    await close(tester);
  });

  testWidgets('hold records and release sends the same path once', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await start(tester);
    expect(find.text('松开发送'), findsOneWidget);
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pump();
    expect(capture.stops, 1);
    expect(sent.single.path, '/local/voice-123.m4a');
    expect(sent.single.seconds, 3);
    expect(activity, [true, false]);
    await close(tester);
  });

  testWidgets('upward slide cancels with red intent and never sends', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 3));
    await gesture.moveBy(const Offset(0, -70));
    await tester.pump();
    expect(find.text('松开取消'), findsOneWidget);
    final label = tester.widget<Text>(find.text('松开取消'));
    expect(label.style?.color, Colors.white);
    await gesture.up();
    await tester.pump();
    expect(sent, isEmpty);
    expect(capture.stops, 0);
    expect(capture.cancels, 1);
    expect(find.text('录音已取消'), findsOneWidget);
    await close(tester);
  });

  testWidgets(
    'rapid upward slide before hold activates preserves cancellation',
    (tester) async {
      await mount(tester);
      final gesture = await tester.startGesture(tester.getCenter(hold));
      await gesture.moveBy(const Offset(0, -70));
      await tester.pump(const Duration(milliseconds: 180));
      now = now.add(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('松开取消'), findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(sent, isEmpty);
      expect(capture.cancels, 1);
      await close(tester);
    },
  );

  testWidgets('moving back below cancellation threshold restores send', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await start(tester);
    await gesture.moveBy(const Offset(0, -70));
    await gesture.moveBy(const Offset(0, 50));
    now = now.add(const Duration(seconds: 2));
    await gesture.up();
    await tester.pump();
    expect(sent, hasLength(1));
    await close(tester);
  });

  testWidgets('under one second cancels with useful feedback', (tester) async {
    await mount(tester);
    final gesture = await start(tester);
    now = now.add(const Duration(milliseconds: 900));
    await gesture.up();
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.text('说话时间太短，请再试一次'), findsOneWidget);
    await close(tester);
  });

  testWidgets('beforeStart gate completes before requesting microphone', (
    tester,
  ) async {
    final gate = Completer<void>();
    await mount(tester, beforeStart: () => gate.future);
    final gesture = await start(tester);
    expect(capture.permissionCalls, 0);
    await gesture.up();
    gate.complete();
    await tester.pump();
    expect(capture.permissionCalls, 0);
    expect(capture.starts, 0);
    await close(tester);
  });

  testWidgets('release while permission opens cannot start later', (
    tester,
  ) async {
    capture.permission = Completer<bool>();
    await mount(tester);
    final gesture = await start(tester);
    await gesture.up();
    capture.permission!.complete(true);
    await tester.pumpAndSettle();
    expect(capture.starts, 0);
    expect(sent, isEmpty);
    expect(find.text('按住说话'), findsOneWidget);
    await close(tester);
  });

  testWidgets('release during asynchronous start cleans up without sending', (
    tester,
  ) async {
    capture.startGate = Completer<void>();
    await mount(tester);
    final gesture = await start(tester);
    await gesture.up();
    capture.startGate!.complete();
    await tester.pump();
    expect(capture.cancels, 1);
    expect(capture.stops, 0);
    expect(sent, isEmpty);
    await close(tester);
  });

  testWidgets('permission denial is Chinese and keeps hold input usable', (
    tester,
  ) async {
    capture.allowed = false;
    await mount(tester);
    final gesture = await start(tester);
    expect(find.text('请在系统设置中允许麦克风权限'), findsOneWidget);
    expect(capture.starts, 0);
    await gesture.up();
    await close(tester);
  });

  testWidgets('background interruption cancels a held recording', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 3));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await gesture.up();
    await tester.pump();
    expect(sent, isEmpty);
    expect(capture.cancels, 1);
    await close(tester);
  });

  testWidgets('focus loss cancels without sending on later release', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await start(tester);
    tester.binding.handleViewFocusChanged(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.unfocused,
        direction: ViewFocusDirection.undefined,
      ),
    );
    await tester.pump();
    await gesture.up();
    expect(sent, isEmpty);
    expect(capture.cancels, 1);
    await close(tester);
  });

  testWidgets(
    'disable cancels recording and never acquires mic while disabled',
    (tester) async {
      await mount(tester);
      final gesture = await start(tester);
      now = now.add(const Duration(seconds: 3));
      enabled.value = false;
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(sent, isEmpty);
      expect(capture.cancels, 1);
      final second = await start(tester);
      expect(capture.starts, 1);
      await second.up();
      await close(tester);
    },
  );

  testWidgets('page route coverage cancels capture', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await mount(tester, navigator: nav);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 3));
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await tester.pumpAndSettle();
    await gesture.up();
    expect(sent, isEmpty);
    expect(capture.cancels, 1);
    await close(tester);
  });

  testWidgets('second finger cancels the first interaction', (tester) async {
    await mount(tester);
    final first = await start(tester);
    final second = await tester.startGesture(
      tester.getCenter(hold),
      pointer: 2,
    );
    await tester.pump();
    await first.up();
    await second.up();
    expect(sent, isEmpty);
    expect(capture.cancels, 1);
    await close(tester);
  });

  for (final cancel in [false, true]) {
    testWidgets('sixty second limit respects cancel=$cancel', (tester) async {
      await mount(tester);
      final gesture = await start(tester);
      if (cancel) await gesture.moveBy(const Offset(0, -70));
      now = now.add(const Duration(seconds: 65));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pump();
      expect(sent, hasLength(cancel ? 0 : 1));
      if (!cancel) expect(sent.single.seconds, 60);
      expect(capture.stops, cancel ? 0 : 1);
      await close(tester);
    });
  }

  testWidgets('interruption while stopping discards rather than sending', (
    tester,
  ) async {
    capture.stopGate = Completer<String?>();
    await mount(tester);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 3));
    await gesture.up();
    enabled.value = false;
    await tester.pump();
    capture.stopGate!.complete('/local/voice-123.m4a');
    await tester.pump();
    expect(sent, isEmpty);
    expect(capture.discarded, ['/local/voice-123.m4a']);
    await close(tester);
  });

  testWidgets('send failure retains recording and requires explicit retry', (
    tester,
  ) async {
    var calls = 0;
    await mount(
      tester,
      onRecorded: (recording) async {
        calls++;
        if (calls == 1) throw StateError('offline');
        sent.add(recording);
      },
    );
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 2));
    await gesture.up();
    await tester.pump();
    expect(find.text('语音未发送，录音已保留'), findsOneWidget);
    expect(capture.discarded, isEmpty);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, 1);
    await tester.tap(find.text('重试发送'));
    await tester.pump();
    expect(calls, 2);
    expect(sent.single.path, '/local/voice-123.m4a');
    expect(capture.starts, 1);
    await close(tester);
  });

  testWidgets('disable during message queue handoff never deletes sent path', (
    tester,
  ) async {
    final sending = Completer<void>();
    await mount(tester, onRecorded: (_) => sending.future);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 2));
    await gesture.up();
    await tester.pump();
    enabled.value = false;
    await tester.pump();
    sending.complete();
    await tester.pump();
    expect(capture.discarded, isEmpty);
    await close(tester);
  });

  testWidgets('screen reader can start then explicitly send without holding', (
    tester,
  ) async {
    await mount(tester, accessible: true);
    expect(find.text('点击录音'), findsOneWidget);
    await tester.tap(hold);
    await tester.pump();
    expect(find.text('发送'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    now = now.add(const Duration(seconds: 4));
    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(sent.single.seconds, 4);
    await close(tester);
  });

  testWidgets('screen reader limit stops but waits for explicit send', (
    tester,
  ) async {
    await mount(tester, accessible: true);
    await tester.tap(hold);
    await tester.pump();
    now = now.add(const Duration(seconds: 60));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(capture.stops, 1);
    expect(sent, isEmpty);
    expect(find.text('已录满 60 秒，确认后发送'), findsOneWidget);
    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(sent.single.seconds, 60);
    expect(capture.stops, 1);
    await close(tester);
  });

  testWidgets(
    'disposal during start cancels after completion and releases backend',
    (tester) async {
      capture.startGate = Completer<void>();
      await mount(tester);
      final gesture = await start(tester);
      await tester.pumpWidget(const SizedBox());
      capture.startGate!.complete();
      await tester.pump();
      await gesture.up();
      expect(capture.disposals, 1);
      expect(sent, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('delete retained recording requires explicit action', (
    tester,
  ) async {
    await mount(
      tester,
      onRecorded: (_) async {
        throw StateError('offline');
      },
    );
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 2));
    await gesture.up();
    await tester.pump();
    expect(capture.discarded, isEmpty);
    await tester.tap(find.text('删除'));
    await tester.pump();
    expect(capture.discarded, ['/local/voice-123.m4a']);
    expect(find.text('按住说话'), findsOneWidget);
    await close(tester);
  });

  testWidgets('large text remains usable in narrow composer', (tester) async {
    await mount(tester, textScale: 2);
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 59));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    await gesture.moveBy(const Offset(0, -70));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await gesture.up();
    await close(tester);
  });

  testWidgets('compact recording and cancellation visual states', (
    tester,
  ) async {
    for (final font in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Geist Sans': 'assets/fonts/Geist.ttf',
      'Noto Sans SC': 'assets/fonts/NotoSansSC.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
    await mount(tester, width: 282);
    await tester.pumpAndSettle();
    await expectLater(
      find.byKey(const ValueKey('capture-golden')),
      matchesGoldenFile('goldens/voice-capture-idle.png'),
    );
    final gesture = await start(tester);
    now = now.add(const Duration(seconds: 7));
    capture.levels.add(.65);
    await tester.pump(const Duration(milliseconds: 200));
    await expectLater(
      find.byKey(const ValueKey('capture-golden')),
      matchesGoldenFile('goldens/voice-capture-recording.png'),
    );
    await gesture.moveBy(const Offset(0, -70));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await expectLater(
      find.byKey(const ValueKey('capture-golden')),
      matchesGoldenFile('goldens/voice-capture-cancel.png'),
    );
    await gesture.up();
    await close(tester);
  });
}
