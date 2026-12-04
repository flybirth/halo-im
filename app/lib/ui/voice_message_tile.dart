import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../theme.dart';

/// Injectable playback boundary; no message URLs or audio are changed here.
abstract class VoicePlaybackBackend extends ChangeNotifier {
  bool get playing;
  bool get completed;
  bool get buffering;
  Duration get position;
  Duration? get duration;
  Object? get failure => null;
  Future<void> load(String url);
  Future<void> loadFile(String path) => load(path);
  Future<void> play();
  Future<void> pause();
  Future<void> rewind();
  Future<void> close();
}

class _AudioPlaybackBackend extends VoicePlaybackBackend {
  final _player = AudioPlayer();
  final _subscriptions = <StreamSubscription<Object?>>[];
  Object? _failure;

  _AudioPlaybackBackend() {
    _subscriptions.addAll([
      _player.playerStateStream.listen((_) => notifyListeners()),
      _player.durationStream.listen((_) => notifyListeners()),
      _player.errorStream.listen((error) {
        _failure = error;
        notifyListeners();
      }),
      // just_audio stops this stream while paused; no idle animation/timer.
      _player
          .createPositionStream(
            steps: 100,
            minPeriod: const Duration(milliseconds: 100),
            maxPeriod: const Duration(milliseconds: 200),
          )
          .listen((_) => notifyListeners()),
    ]);
  }

  @override
  bool get playing => _player.playing && !completed;
  @override
  bool get completed => _player.processingState == ProcessingState.completed;
  @override
  bool get buffering =>
      _player.processingState == ProcessingState.buffering ||
      _player.processingState == ProcessingState.loading;
  @override
  Duration get position => _player.position;
  @override
  Duration? get duration => _player.duration;
  @override
  Object? get failure => _failure;
  @override
  Future<void> load(String url) async {
    await _player.setUrl(url);
  }

  @override
  Future<void> loadFile(String path) => _player.setFilePath(path);

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> rewind() => _player.seek(Duration.zero);
  @override
  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _player.dispose();
    super.dispose();
  }
}

class VoiceMessageTile extends StatefulWidget {
  const VoiceMessageTile({
    super.key,
    required this.url,
    required this.seconds,
    this.mine = false,
    this.enabled = true,
    this.playerFactory,
    this.resolveLocal,
  });

  final String url;
  final int seconds;
  final bool mine;
  final bool enabled;
  @visibleForTesting
  final VoicePlaybackBackend Function()? playerFactory;
  final Future<String?> Function(String url)? resolveLocal;

  /// Used before recording and by lifecycle handling. Invalidates pending loads
  /// as well as pausing the currently audible message.
  static Future<void> pauseActive() => _VoiceMessageTileState.pauseActive();

  @override
  State<VoiceMessageTile> createState() => _VoiceMessageTileState();
}

class _VoiceMessageTileState extends State<VoiceMessageTile>
    with WidgetsBindingObserver {
  static _VoiceMessageTileState? _active;
  static int _request = 0;
  static Future<void>? _pauseBarrier;
  VoicePlaybackBackend? _player;
  bool _loaded = false;
  bool _loading = false;
  bool _failed = false;
  bool _foreground = true;
  bool _routeVisible = true;

  static Future<void> _queuePause(_VoiceMessageTileState? previous) {
    final pending = (_pauseBarrier ?? Future<void>.value()).then(
      (_) => previous?._pause(),
    );
    // A failed previous operation must not poison subsequent attempts.
    final barrier = pending.catchError((Object _) {});
    _pauseBarrier = barrier;
    unawaited(
      barrier.then((_) {
        if (identical(_pauseBarrier, barrier)) _pauseBarrier = null;
      }),
    );
    return pending;
  }

  static Future<void> pauseActive() {
    final previous = _active;
    _active = null;
    _request++;
    return _queuePause(previous);
  }

  @override
  void initState() {
    super.initState();
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (!_routeVisible && _active == this) {
      unawaited(pauseActive().catchError((Object _) {}));
    }
  }

  @override
  void didUpdateWidget(covariant VoiceMessageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled && _active == this) {
      unawaited(pauseActive().catchError((Object _) {}));
    }
    if (oldWidget.url != widget.url) {
      if (_active == this) {
        _active = null;
        _request++;
      }
      unawaited(_releasePlayer().catchError((Object _) {}));
      _loaded = false;
      _loading = false;
      _failed = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && _active == this) {
      unawaited(pauseActive().catchError((Object _) {}));
    }
  }

  void _changed() {
    // A local file iOS cannot open reports failure while the network copy
    // is still available. Let the load finish and switch sources first.
    if (_loading) {
      if (mounted) setState(() {});
      return;
    }
    if (_active == this && _player?.failure != null) {
      _showFailure();
      unawaited(_releasePlayer().catchError((Object _) {}));
      return;
    }
    if (mounted) setState(() {});
  }

  VoicePlaybackBackend _playerFor() =>
      (widget.playerFactory?.call() ?? _AudioPlaybackBackend())
        ..addListener(_changed);

  Future<void> _releasePlayer() async {
    final player = _player;
    _player = null;
    _loaded = false;
    player?.removeListener(_changed);
    await player?.close();
  }

  Future<void> _pause() async {
    if (mounted && _loading) setState(() => _loading = false);
    final player = _player;
    if (player == null) return;
    try {
      await player.pause();
    } catch (_) {
      // Do not start another clip while an unresponsive player remains alive.
      if (identical(_player, player)) await _releasePlayer();
    }
  }

  bool _owns(int request) =>
      mounted &&
      _foreground &&
      _routeVisible &&
      widget.enabled &&
      _active == this &&
      request == _request;

  void _showFailure() {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = true;
    });
    ScaffoldMessenger.maybeOf(context)
      ?..removeCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('语音暂时无法播放，请再试一次'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  Future<void> _toggle() async {
    if (!_foreground || !_routeVisible || !widget.enabled) return;
    if (_active == this && (_loading || _player?.playing == true)) {
      try {
        await pauseActive();
      } catch (_) {
        _showFailure();
      }
      return;
    }
    final uri = Uri.tryParse(widget.url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      _showFailure();
      return;
    }
    final previous = _active;
    _active = this;
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      // Pause transitions are serialized, but network loads are not: a slow
      // first clip never blocks switching to another message.
      await _queuePause(previous == this ? null : previous);
      if (!_owns(request)) return;
      var player = _player ??= _playerFor();
      if (!_loaded) {
        String? local;
        if (widget.resolveLocal != null) {
          try {
            local = await widget.resolveLocal!(widget.url);
          } catch (_) {
            local = null;
          }
          if (!_owns(request)) return;
        }
        var opened = false;
        if (local != null) {
          try {
            await player.loadFile(local);
            opened = player.failure == null;
          } catch (_) {
            opened = false;
          }
        }
        if (!opened) {
          if (local != null) {
            await _releasePlayer();
            if (!_owns(request)) return;
            player = _player = _playerFor();
          }
          await player.load(widget.url);
        }
        if (identical(player, _player)) _loaded = true;
      }
      if (!_owns(request)) return;
      if (player.completed) await player.rewind();
      if (!_owns(request)) return;
      setState(() => _loading = false);
      // play() resolves on pause/completion, not on the first audible frame.
      unawaited(
        player.play().catchError((Object _) async {
          if (!_owns(request)) return;
          _showFailure();
          await _releasePlayer().catchError((Object _) {});
        }),
      );
    } catch (_) {
      if (_owns(request)) {
        _showFailure();
        await _releasePlayer().catchError((Object _) {});
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_active == this) {
      _active = null;
      _request++;
    }
    unawaited(_releasePlayer().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playing = _player?.playing == true;
    final loading = _loading || (_player?.buffering == true && playing);
    final seconds = math.max(0, _player?.duration?.inSeconds ?? widget.seconds);
    final durationMs = _player?.duration?.inMilliseconds ?? seconds * 1000;
    final progress = _player?.completed == true || durationMs <= 0
        ? 0.0
        : ((_player?.position.inMilliseconds ?? 0) / durationMs).clamp(
            0.0,
            1.0,
          );
    final foreground = widget.mine ? LinkxTheme.blue : LinkxTheme.ink;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final status = _failed
        ? '播放失败，点按重试'
        : loading
        ? '正在加载，点按取消'
        : playing
        ? '正在播放，点按暂停'
        : '点按播放';
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: '语音消息，$seconds 秒',
      value: status,
      onTap: widget.enabled ? _toggle : null,
      child: ExcludeSemantics(
        child: SizedBox(
          width: 158 + math.min(seconds, 60) * 0.9,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: widget.enabled ? _toggle : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: motion,
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: playing
                            ? foreground
                            : foreground.withValues(alpha: 0.07),
                      ),
                      alignment: Alignment.center,
                      child: loading && MediaQuery.disableAnimationsOf(context)
                          ? Icon(Icons.more_horiz, color: foreground, size: 23)
                          : loading
                          ? SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: playing ? Colors.white : foreground,
                              ),
                            )
                          : Icon(
                              _failed
                                  ? Icons.refresh_rounded
                                  : playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: playing ? Colors.white : foreground,
                              size: 23,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: const Size(double.infinity, 24),
                          painter: _VoiceWavePainter(
                            color: foreground,
                            progress: progress,
                            emphasized: playing || progress > 0,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '$seconds 秒',
                      style: TextStyle(
                        color: foreground,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Decorative voice motif, not sampled audio amplitude. Its revealed fraction
/// uses the actual playback position, and it does not animate while idle.
class _VoiceWavePainter extends CustomPainter {
  const _VoiceWavePainter({
    required this.color,
    required this.progress,
    required this.emphasized,
  });
  final Color color;
  final double progress;
  final bool emphasized;
  static const _heights = <double>[
    0.22,
    0.42,
    0.7,
    0.46,
    0.92,
    0.64,
    0.4,
    0.78,
    1,
    0.54,
    0.34,
    0.72,
    0.48,
    0.88,
    0.56,
    0.32,
    0.2,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final count = math.min(_heights.length, (size.width / 5).floor());
    if (count <= 0) return;
    final step = size.width / count;
    final paint = Paint()
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < count; index++) {
      final height = _heights[index] * (size.height - 4);
      final x = step * (index + 0.5);
      paint.color = color.withValues(
        alpha: emphasized ? (x / size.width <= progress ? 1 : 0.23) : 0.58,
      );
      canvas.drawLine(
        Offset(x, (size.height - height) / 2),
        Offset(x, (size.height + height) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_VoiceWavePainter oldDelegate) =>
      color != oldDelegate.color ||
      progress != oldDelegate.progress ||
      emphasized != oldDelegate.emphasized;
}
