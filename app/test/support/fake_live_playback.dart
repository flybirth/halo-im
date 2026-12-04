import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:linkx_flutter/live/live_watch_playback.dart';

/// Offline presentation/lifecycle fixture, not evidence of network playback.
class FakeLivePlayback extends LiveWatchPlayback {
  FakeLivePlayback({this.deferInitialization = false, Widget? view})
    : _view = view ?? const ColoredBox(color: Color(0xFF142033));

  static const viewKey = ValueKey('offline-live-picture');
  final bool deferInitialization;
  final Widget _view;
  final openedUrls = <String>[];
  Completer<void>? _initialization;
  bool _ready = false, _playing = false, _closed = false;
  bool _buffering = false, _hasVideo = false;
  bool _recoverableError = false;
  int created = 0, disposed = 0, plays = 0;

  @override
  bool get ready => _ready;
  @override
  bool get playing => _playing;
  bool get played => _playing;
  @override
  bool get buffering => _buffering;
  @override
  bool get hasVideo => _hasVideo;
  @override
  bool get recoverableError => _recoverableError;
  @override
  double get aspectRatio => 16 / 9;

  void initialize() {
    if (_closed) return;
    _ready = true;
    _initialization?.complete();
    _initialization = null;
    notifyListeners();
  }

  @override
  Future<void> open(String url) async {
    if (_closed) return;
    created++;
    openedUrls.add(url);
    _ready = false;
    if (deferInitialization) {
      _initialization = Completer<void>();
      await _initialization!.future;
    } else {
      initialize();
    }
  }

  void setBuffering(bool value, {bool? playing}) {
    if (_closed) return;
    _buffering = value;
    if (playing != null) _playing = playing;
    notifyListeners();
  }

  void fail(String message, {bool recoverable = false}) {
    if (_closed) return;
    _playing = _buffering = false;
    _recoverableError = recoverable;
    onError?.call(message);
    notifyListeners();
  }

  @override
  Future<void> resume() async {
    if (_closed || !_ready || canPlay?.call() == false || _playing) return;
    plays++;
    _playing = _hasVideo = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    if (_closed || !_playing) return;
    _playing = _buffering = false;
    notifyListeners();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    disposed++;
    _ready = _playing = _buffering = _hasVideo = false;
    _initialization?.complete();
    _initialization = null;
    super.dispose();
  }

  @override
  Widget buildView({bool fill = false}) => Center(
    child: AspectRatio(
      aspectRatio: aspectRatio,
      child: KeyedSubtree(key: viewKey, child: _view),
    ),
  );
}
