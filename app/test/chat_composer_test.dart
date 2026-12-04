import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_composer.dart';

void main() {
  for (final width in [320.0, 390.0, 640.0]) {
    testWidgets('composer keeps actions reachable at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var voices = 0;
      var attachments = 0;
      var sends = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 640),
              textScaler: const TextScaler.linear(1.6),
              viewInsets: const EdgeInsets.only(bottom: 240),
            ),
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ChatComposer(
                  controller: controller,
                  onVoice: () => voices++,
                  onAttachments: () => attachments++,
                  onSend: () => sends++,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byTooltip('发送'), findsNothing);
      await tester.tap(find.byTooltip('语音消息'));
      await tester.tap(find.byTooltip('添加附件'));
      expect(voices, 1);
      expect(attachments, 1);
      await tester.enterText(find.byType(TextField), '输入后才出现发送');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      for (final label in ['语音消息', '添加附件', '发送']) {
        final rect = tester.getRect(find.byTooltip(label));
        expect(rect.size.width, greaterThanOrEqualTo(48));
        expect(rect.size.height, greaterThanOrEqualTo(48));
        expect(rect.bottom, lessThanOrEqualTo(400));
      }
      final decoration = tester
          .widget<TextField>(find.byType(TextField))
          .decoration!;
      expect(decoration.focusedBorder!.borderSide, BorderSide.none);
      await tester.tap(find.byTooltip('发送'));
      expect(sends, 1);
      await tester.enterText(find.byType(TextField), '第一行\n第二行\n第三行');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加附件'));
      expect(attachments, 2);
      expect(controller.text, '第一行\n第二行\n第三行');
      await tester.enterText(find.byType(TextField), '   \n ');
      await tester.pumpAndSettle();
      expect(find.byTooltip('发送'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'pending send preserves progress and disables duplicate actions',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var invoked = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: Scaffold(
            body: ChatComposer(
              controller: controller,
              sending: true,
              onVoice: () => invoked = true,
              onAttachments: () => invoked = true,
              onSend: () => invoked = true,
            ),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      for (final label in ['语音消息', '添加附件', '正在发送']) {
        final widgets = tester.widgetList<IconButton>(find.byType(IconButton));
        expect(
          widgets.singleWhere((widget) => widget.tooltip == label).onPressed,
          isNull,
        );
      }
      expect(invoked, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
