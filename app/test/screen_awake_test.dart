import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/screen_awake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('linkx/screen-awake');
  final calls = <bool>[];

  setUp(() {
    calls.clear();
    ScreenAwake.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'keepScreenOn');
          calls.add((call.arguments as Map)['on'] as bool);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    ScreenAwake.debugReset();
  });

  test('the screen stays on until the live and the meeting are both gone', () async {
    await ScreenAwake.acquire();
    await ScreenAwake.acquire();
    await ScreenAwake.release();
    expect(calls, [true]);
    await ScreenAwake.release();
    expect(calls, [true, false]);
  });

  test('an extra release does not wake the phone', () async {
    await ScreenAwake.release();
    expect(calls, isEmpty);
  });

  test('leaving the account turns the screen hold off', () async {
    await ScreenAwake.acquire();
    await ScreenAwake.reset();
    await ScreenAwake.release();
    expect(calls, [true, false]);
  });
}
