import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/system_realtime.dart';
import 'live_cohost.dart';
import 'live_controller.dart';
import 'live_watch_playback.dart';

/// Keeps a live watch playing after its page is popped.
class LiveFloat extends ChangeNotifier {
  LiveFloat({
    required this.streamId,
    required this.live,
    required this.cohost,
    required this.playback,
    required this.realtime,
  });

  final String streamId;
  final LiveController live;
  final LiveCohostSession cohost;
  final LiveWatchPlayback playback;
  final SystemRealtimeClient realtime;
  Future<void> Function()? present;
  bool minimized = false;
  bool closed = false;
  bool opening = false;
  int generation = 0;
  // Completes when the minimized page has left the tree. A tap on the float
  // waits for this so that pop cannot remove the page just restored.
  Completer<void>? shrinkDone;
  bool _disposed = false;

  void beginShrink() {
    final pending = shrinkDone;
    if (pending != null && !pending.isCompleted) return;
    shrinkDone = Completer<void>();
  }

  void finishShrink() {
    final pending = shrinkDone;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  void minimize() {
    if (closed || minimized) return;
    minimized = true;
    notifyListeners();
  }

  void restore() {
    if (closed || !minimized) return;
    minimized = false;
    notifyListeners();
  }

  void close() {
    if (closed) return;
    closed = true;
    notifyListeners();
  }

  Future<void> disposeSession() async {
    close();
    if (_disposed) return;
    _disposed = true;
    // Stop the picture before the leave request returns. The watch page does
    // the same when it is discarded.
    unawaited(cohost.close());
    live.dispose();
    realtime.dispose();
  }
}
