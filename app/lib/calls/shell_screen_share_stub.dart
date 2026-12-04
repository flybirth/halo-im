import 'package:livekit_client/livekit_client.dart';

class ShellScreenShare {
  Future<void> start(LocalParticipant participant, void Function() onStopped) =>
      throw UnsupportedError('Shell screen capture is available on Web only');

  Future<void> stop() async {}
}
