import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/theme.dart';

void main() {
  test('switch has equal white thumbs and outline-free resting states', () {
    final theme = LinkxTheme.light.switchTheme;
    for (final selected in [false, true]) {
      final states = <WidgetState>{if (selected) WidgetState.selected};
      expect(theme.thumbColor!.resolve(states), Colors.white);
      expect(theme.thumbIcon!.resolve(states), isNotNull);
      expect(theme.thumbIcon!.resolve(states)!.icon, isNull);
      expect(theme.trackOutlineWidth!.resolve(states), 0);
      expect(theme.trackOutlineColor!.resolve(states), Colors.transparent);
    }
    expect(theme.trackColor!.resolve({WidgetState.selected}), LinkxTheme.blue);
    expect(theme.trackColor!.resolve({}), const Color(0xFFCBD3DF));
    expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
  });

  test('disabled and keyboard-focused states remain distinguishable', () {
    final theme = LinkxTheme.light.switchTheme;
    expect(
      theme.trackColor!.resolve({WidgetState.disabled}),
      isNot(theme.trackColor!.resolve({})),
    );
    expect(
      theme.trackColor!.resolve({WidgetState.disabled, WidgetState.selected}),
      isNot(theme.trackColor!.resolve({WidgetState.selected})),
    );
    expect(
      theme.trackOutlineColor!.resolve({WidgetState.focused}),
      LinkxTheme.blue,
    );
    expect(theme.trackOutlineWidth!.resolve({WidgetState.focused}), 2);
    expect(
      theme.overlayColor!.resolve({WidgetState.focused})!.a,
      greaterThan(0),
    );
    expect(
      theme.overlayColor!.resolve({WidgetState.disabled, WidgetState.focused}),
      Colors.transparent,
    );
  });

  testWidgets(
    'native switch keeps touch, keyboard, disabled and semantics behavior',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      var value = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: LinkxTheme.light,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) => Column(
                children: [
                  Switch(
                    key: const ValueKey('enabled-switch'),
                    value: value,
                    focusNode: focus,
                    onChanged: (next) => setState(() => value = next),
                  ),
                  const Switch(
                    key: ValueKey('disabled-switch'),
                    value: false,
                    onChanged: null,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final enabled = find.byKey(const ValueKey('enabled-switch'));
      final disabled = find.byKey(const ValueKey('disabled-switch'));
      expect(tester.getSize(enabled).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(enabled).width, greaterThanOrEqualTo(48));
      await tester.tap(enabled);
      await tester.pumpAndSettle();
      expect(value, isTrue);
      expect(
        tester.getSemantics(enabled),
        isSemantics(
          hasToggledState: true,
          isToggled: true,
          isEnabled: true,
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(value, isFalse);
      await tester.tap(disabled);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(disabled).value, isFalse);
      expect(tester.widget<Switch>(disabled).onChanged, isNull);
      expect(
        tester.getSemantics(disabled),
        isSemantics(
          hasToggledState: true,
          isToggled: false,
          isEnabled: false,
        ),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets('switch visual states', (tester) async {
    final highlightStrategy = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy = highlightStrategy,
    );
    tester.view.physicalSize = const Size(240, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: RepaintBoundary(
          key: const ValueKey('switch-preview'),
          child: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(value: true, onChanged: (_) {}),
                  Switch(value: false, onChanged: (_) {}),
                  Switch(value: false, focusNode: focus, onChanged: (_) {}),
                  const Switch(value: true, onChanged: null),
                  const Switch(value: false, onChanged: null),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    await expectLater(
      find.byKey(const ValueKey('switch-preview')),
      matchesGoldenFile('goldens/switch-states.png'),
    );
    expect(tester.takeException(), isNull);
  });
}
