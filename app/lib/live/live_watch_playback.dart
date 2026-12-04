import 'package:flutter/widgets.dart';

import 'live_controller.dart';

/// View-facing state for the low-latency live player. Keeping this separate
/// from a native SDK lets layout/lifecycle tests use a fully offline player.
abstract class LiveWatchPlayback extends ChangeNotifier
    implements LivePlayback {
  void Function(String)? onError;
  bool Function()? canPlay;

  bool get ready;
  bool get playing;
  bool get buffering;
  bool get hasVideo;
  /// Only an explicitly classified transient failure may trigger auto-retry.
  bool get recoverableError => false;
  double get aspectRatio;

  /// Builds only the existing media surface; it must not create a connection.
  /// The picture always stays whole. [fill] is ignored by the watch page,
  /// which letterboxes a screen share instead of cropping it.
  Widget buildView({bool fill = false});
}
