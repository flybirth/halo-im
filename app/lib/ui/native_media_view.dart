import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_video_view.dart';

import '../calls/call_controller.dart';
import '../calls/hybrid_call_media.dart';

class NativeMediaView extends StatelessWidget {
  const NativeMediaView({
    super.key,
    required this.media,
    this.userId = '',
    this.screen = false,
  });
  final CallMedia media;
  final String userId;
  final bool screen;
  @override
  Widget build(BuildContext context) {
    final current = media;
    if (current is HybridCallMedia) {
      return ListenableBuilder(
        listenable: current,
        builder: (_, _) {
          if (current.provider == 'tencent') return _tencent();
          final track = current.track(userId: userId, screen: screen);
          return track == null
              ? const ColoredBox(color: Colors.black)
              : VideoTrackRenderer(track, fit: VideoViewFit.contain);
        },
      );
    }
    return _tencent();
  }

  Widget _tencent() => TRTCCloudVideoView(
    onViewCreated: (view) {
      if (screen && media is HybridCallMedia) {
        (media as HybridCallMedia).bindScreen(userId, view);
      } else if (userId.isEmpty) {
        media.bindLocal(view);
      } else {
        media.bindRemote(userId, view);
      }
    },
  );
}
