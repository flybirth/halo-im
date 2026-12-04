import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/calls/hybrid_call_media.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/call_page.dart';

import 'support/fakes.dart';

const _surfaceKey = ValueKey('call-controls-surface');

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

Future<AppController> _show(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool video = true,
  bool remoteVideo = false,
  CallPhase phase = CallPhase.calling,
  String error = '',
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final fixture = ApiFixture((_) => ok());
  final app = AppController(
    api: fixture.api,
    vault: fixture.vault,
    im: OpenImService(fixture.origins, 2),
  );
  app.calls
    ..phase = phase
    ..peerName = '测试好友和一个很长的名字'
    ..video = video
    ..camera = true
    ..remoteVideo = remoteVideo
    ..remoteId = remoteVideo ? 'peer' : ''
    ..room = 'ui-preview-only'
    ..error = error;
  // Render only a placeholder: never initialize a camera, SDK, or real call.
  (app.calls.media as HybridCallMedia).provider = 'cn2';
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    app.calls.dispose();
    (app.calls.media as HybridCallMedia).dispose();
    app.im.dispose();
    await tester.pump();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: LinkxTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          padding: const EdgeInsets.only(top: 24, bottom: 28),
        ),
        child: child!,
      ),
      home: ListenableBuilder(
        listenable: app.calls,
        builder: (context, _) => CallPage(app: app),
      ),
    ),
  );
  await tester.pump();
  return app;
}

void main() {
  testWidgets('call buttons above the navigator do not lose their overlay', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final fixture = ApiFixture((_) => ok());
    final app = AppController(
      api: fixture.api,
      vault: fixture.vault,
      im: OpenImService(fixture.origins, 2),
    );
    app.calls
      ..phase = CallPhase.calling
      ..peerName = 'qa01'
      ..video = false;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      app.calls.dispose();
      (app.calls.media as HybridCallMedia).dispose();
      app.im.dispose();
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        // Same place as the live call layer: outside the navigator, which is
        // the only overlay a normal page can see.
        builder: (context, child) => Stack(
          children: [
            child!,
            Positioned.fill(
              child: Overlay(
                initialEntries: [
                  OverlayEntry(builder: (context) => CallPage(app: app)),
                ],
              ),
            ),
          ],
        ),
        home: const SizedBox.shrink(),
      ),
    );
    await tester.pump();
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byTooltip('静音').hitTestable(), findsOneWidget);
    expect(find.byTooltip('挂断').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('waiting call has no black panel or decorative shadow', (
    tester,
  ) async {
    await _show(tester);
    final decoration =
        tester.widget<DecoratedBox>(find.byKey(_surfaceKey)).decoration
            as BoxDecoration;
    expect(decoration.color, isNull);
    expect(decoration.gradient, isNull);
    expect(decoration.boxShadow, isNull);
    expect(decoration.borderRadius, isNull);
    for (final tooltip in ['静音', '切换到听筒', '关闭摄像头', '切换镜头', '挂断']) {
      final target = find.byTooltip(tooltip);
      expect(target.hitTestable(), findsOneWidget);
      final size = tester.getSize(target);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    expect(
      tester.getBottomLeft(find.text('等待对方接听…')).dy,
      lessThan(tester.getTopLeft(find.byKey(_surfaceKey)).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'live video uses a borderless scrim and opaque readable buttons',
    (tester) async {
      await _show(tester, remoteVideo: true, phase: CallPhase.connected);
      final decoration =
          tester.widget<DecoratedBox>(find.byKey(_surfaceKey)).decoration
              as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.colors.first.a, 0);
      expect(decoration.color, isNull);
      expect(decoration.borderRadius, isNull);
      expect(
        _contrast(
          Colors.white,
          Color.alphaBlend(gradient.colors[1], Colors.white),
        ),
        greaterThan(4.5),
      );
      for (final button in tester.widgetList<IconButton>(
        find.byType(IconButton),
      )) {
        final states = button.isSelected == true
            ? {WidgetState.selected}
            : <WidgetState>{};
        final style = button.style!;
        final background = style.backgroundColor!.resolve(states)!;
        final foreground = style.foregroundColor!.resolve(states)!;
        expect(background.a, 1);
        expect(_contrast(foreground, background), greaterThan(3));
      }
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('remote-peer'))).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byTooltip('挂断')).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small portrait keeps actions and system bottom inset clear', (
    tester,
  ) async {
    await _show(tester, size: const Size(320, 480));
    expect(find.byTooltip('挂断').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(find.byTooltip('挂断')).dy, lessThan(452));
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('local'))).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byKey(_surfaceKey)).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('landscape places all actions in one row with large text', (
    tester,
  ) async {
    await _show(tester, size: const Size(720, 360), scale: 1.8);
    expect(
      tester.getTopLeft(find.byTooltip('静音')).dy,
      tester.getTopLeft(find.byTooltip('挂断')).dy,
    );
    for (final tooltip in ['静音', '切换到听筒', '关闭摄像头', '切换镜头', '挂断']) {
      expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'large text and long error can scroll to hangup without overflow',
    (tester) async {
      await _show(
        tester,
        size: const Size(320, 480),
        scale: 2,
        error: '网络连接暂时中断，请检查网络后重新连接。请确认当前网络连接可用。',
      );
      await tester.ensureVisible(find.byTooltip('挂断'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('挂断').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ringing offers only accept and reject without black panel', (
    tester,
  ) async {
    await _show(tester, phase: CallPhase.ringing);
    expect(find.byTooltip('拒绝').hitTestable(), findsOneWidget);
    expect(find.byTooltip('接听').hitTestable(), findsOneWidget);
    expect(find.byTooltip('挂断'), findsNothing);
    expect(find.byTooltip('静音'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'voice call controls retain state, labels, and collapse behavior',
    (tester) async {
      final app = await _show(tester, video: false);
      final semantics = tester.ensureSemantics();
      await tester.tap(find.byTooltip('静音'));
      await tester.pump();
      expect(app.calls.muted, isTrue);
      expect(find.byTooltip('取消静音').hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == '取消静音',
              ),
            )
            .isSelected,
        isTrue,
      );
      expect(find.byTooltip('关闭摄像头'), findsNothing);
      expect(find.byTooltip('切换镜头'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, '收起通话'));
      await tester.pump();
      expect(app.calls.minimized, isTrue);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );
}
