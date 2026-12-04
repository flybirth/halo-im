import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import '../core/api_error.dart';
import '../core/attachment_cache.dart';
import '../core/user_feedback_error.dart';
import '../theme.dart';

class VoiceRecording {
  const VoiceRecording(this.path, this.seconds);
  final String path;
  final int seconds;
}

/// A narrow recording boundary so interaction tests never open a microphone.
abstract interface class VoiceCaptureBackend {
  Future<bool> requestPermission();
  Future<void> start(String userId);
  Stream<double> get amplitudes;
  Future<String?> stop();
  Future<void> cancel();
  Future<void> discard(String path);
  Future<void> dispose();
}

class _DeviceCapture implements VoiceCaptureBackend {
  AudioRecorder? _recorder;
  String? _path;
  bool _active = false;
  AudioRecorder get _device => _recorder ??= AudioRecorder();

  @override
  Future<bool> requestPermission() => _device.hasPermission();

  @override
  Future<void> start(String userId) async {
    final directory = await AttachmentCache.forUser(userId).directory();
    _path =
        '${directory.path}/voice-${DateTime.now().microsecondsSinceEpoch}.m4a';
    _active = true;
    await _device.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 64000,
        sampleRate: 44100,
      ),
      path: _path!,
    );
  }

  @override
  Stream<double> get amplitudes => _device
      .onAmplitudeChanged(const Duration(milliseconds: 120))
      .map((amplitude) => ((amplitude.current + 48) / 48).clamp(0.0, 1.0));

  @override
  Future<String?> stop() async {
    final path = await _device.stop();
    _active = false;
    return path;
  }

  @override
  Future<void> cancel() async {
    if (!_active) return;
    try {
      await _device.cancel();
    } finally {
      _active = false;
    }
  }

  @override
  Future<void> discard(String path) async {
    // Never delete an arbitrary path returned by a platform callback.
    if (path != _path) return;
    final file = File(path);
    if (await file.exists()) await file.delete();
    _path = null;
  }

  @override
  Future<void> dispose() async {
    try {
      await cancel();
    } finally {
      await _recorder?.dispose();
    }
  }
}

enum _CapturePhase {
  idle,
  preparing,
  recording,
  stopping,
  ready,
  sending,
  retry,
}

/// Inline, hold-to-talk input. Interruptions always cancel, never auto-send.
class VoiceCapture extends StatefulWidget {
  const VoiceCapture({
    super.key,
    required this.userId,
    required this.onRecorded,
    required this.beforeStart,
    this.enabled = true,
    this.onActiveChanged,
    this.backend,
    this.now,
  });
  final String userId;
  final Future<void> Function(VoiceRecording) onRecorded;
  final Future<void> Function() beforeStart;
  final bool enabled;
  final ValueChanged<bool>? onActiveChanged;
  final VoiceCaptureBackend? backend;
  final DateTime Function()? now;

  @override
  State<VoiceCapture> createState() => _VoiceCaptureState();
}

class _VoiceCaptureState extends State<VoiceCapture>
    with WidgetsBindingObserver {
  late final VoiceCaptureBackend _backend;
  _CapturePhase _phase = _CapturePhase.idle;
  Timer? _holdTimer, _clockTimer;
  StreamSubscription<double>? _amplitudes;
  Future<void>? _startTask, _finishTask;
  int? _pointer;
  int _generation = 0;
  double _startY = 0, _level = 0;
  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;
  bool _cancelIntent = false, _accessible = false, _latched = false;
  bool _foreground = true, _focused = true, _visible = true;
  String? _feedback;
  VoiceRecording? _pending;

  DateTime get _now => (widget.now ?? DateTime.now)();
  bool get _usable =>
      mounted && widget.enabled && _foreground && _focused && _visible;
  bool get _busy => _phase != _CapturePhase.idle;
  bool _valid(int generation) => _usable && _generation == generation;

  @override
  void initState() {
    super.initState();
    _backend = widget.backend ?? _DeviceCapture();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _accessible = MediaQuery.accessibleNavigationOf(context);
    final visible =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (_visible && !visible) _interrupt();
    _visible = visible;
  }

  @override
  void didUpdateWidget(VoiceCapture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.enabled && !widget.enabled) ||
        oldWidget.userId != widget.userId) {
      _interrupt();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _interrupt();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    _focused = event.state == ViewFocusState.focused;
    if (!_focused) _interrupt();
  }

  void _setPhase(_CapturePhase phase) {
    final wasBusy = _busy;
    _phase = phase;
    if (mounted) setState(() {});
    if (wasBusy != _busy) {
      final busy = _busy;
      // Also safe when a parent disables capture during its own build.
      scheduleMicrotask(() {
        if (mounted) widget.onActiveChanged?.call(busy);
      });
    }
  }

  void _pointerDown(PointerDownEvent event) {
    if (_accessible || !_usable) return;
    if (_pointer != null) {
      _interrupt(message: '录音已取消');
      return;
    }
    if (_busy) return;
    _pointer = event.pointer;
    _startY = event.position.dy;
    _cancelIntent = false;
    _latched = false;
    _holdTimer = Timer(const Duration(milliseconds: 160), () {
      if (_pointer != null && _usable) _begin();
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    if (_pointer != event.pointer) return;
    final cancel = _startY - event.position.dy >= 64;
    if (cancel != _cancelIntent) {
      setState(() => _cancelIntent = cancel);
      unawaited(HapticFeedback.selectionClick().catchError((Object _) {}));
    }
  }

  void _pointerUp(PointerUpEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    _holdTimer?.cancel();
    if (_cancelIntent) {
      _interrupt(message: '录音已取消');
    } else if (_phase == _CapturePhase.recording) {
      _finishTask = _finish();
    } else if (_phase == _CapturePhase.preparing) {
      _interrupt(message: '请重新按住说话');
    }
  }

  void _begin({bool latched = false}) {
    if (!_usable || _busy) return;
    _latched = latched;
    if (latched) _cancelIntent = false;
    _feedback = null;
    _elapsed = Duration.zero;
    final generation = ++_generation;
    _setPhase(_CapturePhase.preparing);
    _startTask = _start(generation);
  }

  Future<void> _start(int generation) async {
    bool started = false;
    try {
      await widget.beforeStart();
      if (!_valid(generation)) return;
      final allowed = await _backend.requestPermission();
      if (!_valid(generation)) return;
      if (!allowed) {
        throw const ApiError('请在系统设置中允许麦克风权限');
      }
      await _backend.start(widget.userId);
      started = true;
      if (!_valid(generation)) {
        await _backend.cancel();
        return;
      }
      _startedAt = _now;
      _setPhase(_CapturePhase.recording);
      unawaited(HapticFeedback.lightImpact().catchError((Object _) {}));
      _amplitudes = _backend.amplitudes.listen(
        (level) {
          if (_valid(generation) && _phase == _CapturePhase.recording) {
            setState(() => _level = level.isFinite ? level.clamp(0.0, 1.0) : 0);
          }
        },
        onError: (_) {
          // A missing level meter does not invalidate an otherwise valid recording.
        },
      );
      _clockTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!_valid(generation)) return;
        _elapsed = _now.difference(_startedAt!);
        if (_elapsed >= const Duration(seconds: 60)) {
          _pointer = null;
          if (_cancelIntent) {
            _interrupt(message: '录音已取消');
          } else {
            _finishTask = _finish(send: !_latched);
          }
        } else {
          setState(() {});
        }
      });
    } catch (error) {
      await _quietCancel();
      if (_valid(generation)) {
        _feedback = userFeedbackError(error);
        _setPhase(_CapturePhase.idle);
      }
    } finally {
      if (!started || !_valid(generation)) {
        if (mounted && _phase == _CapturePhase.preparing) {
          _setPhase(_CapturePhase.idle);
        }
      }
    }
  }

  void _stopMeter() {
    _holdTimer?.cancel();
    _clockTimer?.cancel();
    unawaited(_amplitudes?.cancel().catchError((Object _) {}));
    _amplitudes = null;
  }

  Future<void> _quietCancel() async {
    try {
      await _backend.cancel();
    } catch (_) {
      // Lifecycle/OS interruption may already have released the microphone.
    }
  }

  void _interrupt({String message = '录音已取消，未发送'}) {
    ++_generation;
    _pointer = null;
    _stopMeter();
    if (_phase == _CapturePhase.preparing) {
      _feedback = message;
      // Keep input locked until start/permission resolves and cleanup finishes.
    } else if (_phase == _CapturePhase.recording) {
      _feedback = message;
      _setPhase(_CapturePhase.stopping);
      _finishTask = _quietCancel().whenComplete(() {
        if (mounted) _setPhase(_CapturePhase.idle);
      });
    }
  }

  Future<void> _finish({bool send = true}) async {
    if (_phase != _CapturePhase.recording) return;
    final generation = _generation;
    _elapsed = _now.difference(_startedAt!);
    _stopMeter();
    _setPhase(_CapturePhase.stopping);
    try {
      if (_elapsed < const Duration(seconds: 1)) {
        await _quietCancel();
        if (mounted) _feedback = '说话时间太短，请再试一次';
        return;
      }
      final path = await _backend.stop();
      if (path == null || path.isEmpty) {
        throw const ApiError('录音未保存，请重新录制');
      }
      if (!_valid(generation)) {
        await _backend.discard(path);
        return;
      }
      _pending = VoiceRecording(path, _elapsed.inSeconds.clamp(1, 60));
      if (send) {
        await _sendPending();
      } else {
        _feedback = '已录满 60 秒，确认后发送';
        _setPhase(_CapturePhase.ready);
      }
    } catch (error) {
      await _quietCancel();
      if (mounted) _feedback = userFeedbackError(error);
    } finally {
      if (mounted && _phase == _CapturePhase.stopping) {
        _setPhase(_CapturePhase.idle);
      }
    }
  }

  Future<void> _sendPending() async {
    final recording = _pending;
    if (!_usable || recording == null || _phase == _CapturePhase.sending) {
      return;
    }
    _setPhase(_CapturePhase.sending);
    try {
      await widget.onRecorded(recording);
      _pending = null;
      _feedback = null;
      if (mounted) _setPhase(_CapturePhase.idle);
    } catch (_) {
      if (mounted) {
        _feedback = '语音未发送，录音已保留';
        _setPhase(_CapturePhase.retry);
      }
    }
  }

  Future<void> _discardPending() async {
    final recording = _pending;
    if (recording == null) return;
    _setPhase(_CapturePhase.stopping);
    try {
      await _backend.discard(recording.path);
      _pending = null;
      _feedback = '录音已删除';
      if (mounted) _setPhase(_CapturePhase.idle);
    } catch (_) {
      if (mounted) {
        _feedback = '暂时无法删除，请重试';
        _setPhase(_CapturePhase.retry);
      }
    }
  }

  @override
  void dispose() {
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    _stopMeter();
    unawaited(() async {
      try {
        await _startTask;
        await _finishTask;
        await _quietCancel();
      } catch (_) {
        // Native stream/start/stop teardown can fail after this view is gone.
        // Release the recorder without surfacing a detached async exception.
        await _quietCancel();
      } finally {
        try {
          await _backend.dispose();
        } catch (_) {
          // A released native recorder must not surface an unhandled error.
        }
      }
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recording = _phase == _CapturePhase.recording;
    final cancel = recording && _cancelIntent;
    final color = cancel ? const Color(0xFFC3364B) : LinkxTheme.blue;
    final label = switch (_phase) {
      _CapturePhase.preparing => '准备录音…',
      _CapturePhase.recording =>
        cancel
            ? '松开取消'
            : _latched
            ? '正在录音'
            : '松开发送',
      _CapturePhase.stopping => '正在结束…',
      _CapturePhase.sending => '正在发送…',
      _CapturePhase.ready => '录音已完成',
      _CapturePhase.retry => '录音已保留',
      _CapturePhase.idle => _accessible ? '点击录音' : '按住说话',
    };
    final canStart = _usable && !_busy;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (recording)
          Semantics(
            liveRegion: _cancelIntent,
            label: cancel ? '松开取消录音' : '正在录音，上滑取消',
            child: Container(
              key: const ValueKey('voice-capture-status'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cancel
                    ? const Color(0xFFFFEFF1)
                    : const Color(0xFFEDF2FF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        cancel ? Icons.close_rounded : Icons.mic_rounded,
                        size: 18,
                        color: color,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ExcludeSemantics(
                          child: _LevelMeter(level: _level, color: color),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        flex: 3,
                        child: Text(
                          '${_elapsed.inSeconds.clamp(0, 60)} / 60 秒',
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    cancel
                        ? '松开手指，取消这条语音'
                        : _latched
                        ? '录好后点击发送'
                        : '上滑取消 · 松开发送',
                    style: TextStyle(color: color, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        if (_feedback != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _feedback!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: LinkxTheme.ink),
              ),
            ),
          ),
        if (_phase == _CapturePhase.retry ||
            _phase == _CapturePhase.ready ||
            (recording && _latched))
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _pending != null
                      ? _discardPending
                      : () => _interrupt(message: '录音已取消'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(_phase == _CapturePhase.retry ? '删除' : '取消'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: !_usable
                      ? null
                      : _pending != null
                      ? _sendPending
                      : () {
                          _finishTask = _finish();
                        },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  child: Text(_phase == _CapturePhase.retry ? '重试发送' : '发送'),
                ),
              ),
            ],
          )
        else
          Semantics(
            button: true,
            enabled: canStart || recording,
            label: recording ? label : '开始录音',
            hint: recording ? '上滑取消，松开发送' : '按住说话，或使用无障碍操作开始录音',
            onTap: canStart ? () => _begin(latched: true) : null,
            excludeSemantics: true,
            child: Listener(
              onPointerDown: _pointerDown,
              onPointerMove: _pointerMove,
              onPointerUp: _pointerUp,
              onPointerCancel: (event) {
                if (_pointer == event.pointer) _interrupt();
              },
              child: GestureDetector(
                key: const ValueKey('voice-hold-button'),
                behavior: HitTestBehavior.opaque,
                onTap: _accessible && canStart
                    ? () => _begin(latched: true)
                    : null,
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  constraints: const BoxConstraints(minHeight: 48),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: recording ? color : const Color(0xFFF0F3F8),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: recording
                          ? Colors.white
                          : widget.enabled
                          ? LinkxTheme.ink
                          : LinkxTheme.muted,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LevelMeter extends StatelessWidget {
  const _LevelMeter({required this.level, required this.color});
  final double level;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 22,
    child: CustomPaint(painter: _LevelPainter(level, color)),
  );
}

class _LevelPainter extends CustomPainter {
  _LevelPainter(this.level, this.color);
  final double level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final count = math.max(3, (size.width / 7).floor());
    final step = size.width / count;
    for (var i = 0; i < count; i++) {
      final envelope = .35 + .65 * math.sin((i + 1) / (count + 1) * math.pi);
      final height = 3 + level * envelope * (size.height - 3);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * step, (size.height - height) / 2, 3, height),
          const Radius.circular(2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LevelPainter oldDelegate) =>
      oldDelegate.level != level || oldDelegate.color != color;
}
