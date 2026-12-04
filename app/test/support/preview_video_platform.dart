import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Offline white video surface: makes unreadable white-on-video chrome obvious.
class PreviewVideoPlatform extends VideoPlayerPlatform {
  int created = 0;
  int disposed = 0;
  bool played = false;

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async =>
      ++created;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 82),
      size: const Size(1920, 1080),
    ),
  );
  @override
  Future<void> dispose(int playerId) async => disposed++;
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async => played = true;
  @override
  Future<void> pause(int playerId) async => played = false;
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const ColoredBox(
    color: Color(0xFFFFFFFF),
    child: Center(
      child: Text('VIDEO PREVIEW', style: TextStyle(color: Color(0xFF142033))),
    ),
  );
}
