import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/calls/hybrid_call_media.dart';
import 'package:linkx_flutter/core/system_realtime.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/meetings/meeting_controller.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/call_page.dart';
import 'package:linkx_flutter/ui/live_pages.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';

import 'support/fakes.dart';

double contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

AppController appFor(ApiFixture fixture) => AppController(
  api: fixture.api,
  vault: fixture.vault,
  im: OpenImService(fixture.origins, 2),
);

class PreviewMeeting extends MeetingController {
  PreviewMeeting({required super.api, required super.media})
    : super(userId: 'self', initial: {'meeting_id': 'preview'});

  @override
  Future<void> connect({required bool video}) async {}

  @override
  Future<void> leave() async {}
}

void main() {
  testWidgets('dark call page uses light system icons and readable controls', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final app = appFor(fixture);
    app.calls
      ..phase = CallPhase.failed
      ..peerName = '测试好友'
      ..room = 'preview-room'
      ..error = '连接暂时中断';
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: CallPage(app: app),
      ),
    );
    final overlay = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>).last,
    );
    expect(overlay.value.statusBarIconBrightness, Brightness.light);

    final retry = find.widgetWithText(TextButton, '重新连接');
    final retryButton = tester.widget<TextButton>(retry);
    final retryColor = retryButton.style!.foregroundColor!.resolve({})!;
    expect(retryColor, Colors.white);
    expect(contrast(retryColor, const Color(0xFF591F31)), greaterThan(4.5));
    expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));

    final collapse = find.widgetWithText(TextButton, '收起通话');
    final collapseStyle = tester.widget<TextButton>(collapse).style!;
    final backing = collapseStyle.backgroundColor!.resolve({})!;
    expect(
      contrast(Colors.white, Color.alphaBlend(backing, Colors.white)),
      greaterThan(4.5),
    );
    expect(tester.getSize(collapse).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    app.calls.dispose();
    (app.calls.media as HybridCallMedia).dispose();
    app.im.dispose();
    await tester.pump();
  });

  testWidgets(
    'live controls stay readable over bright video with 48px targets',
    (tester) async {
      final fixture = ApiFixture((_) => ok({'status': 'ended'}));
      await fixture.vault.save(session());
      final app = appFor(fixture);
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: LiveWatchPage(
            app: app,
            streamId: 'preview',
            realtimeFactory: (api) => SystemRealtimeClient(
              api: api,
              socketFactory: (_) async => throw StateError('offline fixture'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final tooltip in ['播放/暂停', '横屏观看']) {
        final finder = find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == tooltip,
        );
        final button = tester.widget<IconButton>(finder);
        final style = button.style!;
        final backing = style.backgroundColor!.resolve({})!;
        expect(
          contrast(
            style.foregroundColor!.resolve({})!,
            Color.alphaBlend(backing, Colors.white),
          ),
          greaterThan(4.5),
        );
        final size = tester.getSize(finder);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      app.im.dispose();
      await tester.pump();
    },
  );

  testWidgets('meeting names keep a dark local backing and ellipsis', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final app = appFor(fixture);
    final media = HybridCallMedia();
    final room = PreviewMeeting(api: fixture.api, media: media)
      ..participants = [
        {'user_id': 'self', 'nickname': '测试主持人', 'role': 'host'},
      ];
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: MeetingRoomPage(app: app, room: room, media: media, video: false),
      ),
    );
    await tester.pumpAndSettle();
    final name = find.text('测试主持人 · 主持人');
    final label = tester.widget<Text>(name);
    expect(label.style!.color, Colors.white);
    expect(label.maxLines, 1);
    expect(label.overflow, TextOverflow.ellipsis);
    final backing = tester
        .widgetList<DecoratedBox>(
          find.ancestor(of: name, matching: find.byType(DecoratedBox)),
        )
        .map((widget) => widget.decoration)
        .whereType<BoxDecoration>()
        .firstWhere(
          (decoration) => decoration.color == const Color(0xB3000000),
        );
    expect(
      contrast(Colors.white, Color.alphaBlend(backing.color!, Colors.white)),
      greaterThan(4.5),
    );
    final pill = find.ancestor(
      of: name,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color ==
                const Color(0xB3000000),
      ),
    );
    expect(
      find.descendant(of: pill, matching: find.byIcon(Icons.mic_off)),
      findsOneWidget,
    );
    expect(
      tester.widget<Icon>(
        find.descendant(of: pill, matching: find.byIcon(Icons.mic_off)),
      ).semanticLabel,
      '静音',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    room.dispose();
    media.dispose();
    app.im.dispose();
    await tester.pump();
  });
}
