import 'dart:async';

import 'package:flutter/widgets.dart';

import '../calls/hybrid_call_media.dart';
import 'meeting_controller.dart';

/// Keeps a meeting connected after its page is popped.
/// The page comes back through [present]; closing the float ends it.
class MeetingFloat extends ChangeNotifier {
  MeetingFloat({
    required this.room,
    required this.media,
    required this.video,
  });

  final MeetingController room;
  final HybridCallMedia media;
  final bool video;
  WidgetBuilder? pageBuilder;
  Future<void> Function()? present;
  bool minimized = false;
  bool closed = false;
  bool opening = false;
  bool opened = false;
  int generation = 0;
  // Completes when the minimized page has left the tree. A tap on the float
  // waits for this so it does not push a new page under an in-flight pop.
  Completer<void>? shrinkDone;
  final done = Completer<void>();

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
    if (!done.isCompleted) done.complete();
    notifyListeners();
  }
}
