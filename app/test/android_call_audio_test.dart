import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/android_call_audio.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'call_controller_test.dart' show FakeCallMedia;
import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'foreground ringtone follows invitation, not outgoing/connected phases',
    () async {
      const channel = MethodChannel('test/call_audio');
      final commands = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            commands.add(call);
            return null;
          });
      final fixture = ApiFixture((_) => ok());
      final media = FakeCallMedia();
      final calls = CallController(
        api: fixture.api,
        im: OpenImService(fixture.origins, 2),
        media: media,
        requestPermissions: (_) async {},
      );
      final audio = AndroidCallAudio(calls, channel: channel, android: true);
      audio.start();
      calls.phase = CallPhase.calling;
      calls.incoming = false;
      calls.minimize(false);
      await pumpEventQueue();
      expect(commands.single.method, 'ringback');
      expect(commands.single.arguments, true);
      calls.incoming = true;
      calls.phase = CallPhase.ringing;
      calls.minimize(false);
      await pumpEventQueue();
      expect(
        commands.where((call) => call.method == 'ring').single.arguments,
        true,
      );
      calls.phase = CallPhase.connecting;
      calls.minimize(false);
      await pumpEventQueue();
      expect(commands.last.arguments, false);
      await audio.stop();
      calls.dispose();
      await media.controller.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );
}
