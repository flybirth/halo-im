import 'dart:math' as math;

import 'package:flutter/material.dart';

enum ShellLaunchStage { routing, loading, failed }

const shellLaunchBackground = Color(0xFFF3F8FF);
const _blue = Color(0xFF087DE6);
const _ink = Color(0xFF142B48);
const _muted = Color(0xFF526781);

class ShellLaunchView extends StatefulWidget {
  const ShellLaunchView({
    super.key,
    required this.stage,
    required this.onRetry,
  });

  final ShellLaunchStage stage;
  final VoidCallback onRetry;

  @override
  State<ShellLaunchView> createState() => _ShellLaunchViewState();
}

class _ShellLaunchViewState extends State<ShellLaunchView>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  bool get _failed => widget.stage == ShellLaunchStage.failed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(covariant ShellLaunchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateMotion();
  }

  void _updateMotion() {
    if (_failed || MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final status = switch (widget.stage) {
      ShellLaunchStage.routing => '正在选择连接线路',
      ShellLaunchStage.loading => '正在加载 Halo',
      ShellLaunchStage.failed => '暂时无法打开 Halo',
    };
    return ColoredBox(
      color: shellLaunchBackground,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(0, bounds.maxHeight - 24),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 192,
                      child: CustomPaint(
                        painter: _LaunchRings(_motion, active: !_failed),
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(25),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x220773CC),
                                  blurRadius: 30,
                                  offset: Offset(0, 12),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(25),
                              child: Image.asset(
                                'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
                                width: 88,
                                height: 88,
                                excludeFromSemantics: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Semantics(
                      liveRegion: true,
                      child: AnimatedSwitcher(
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        child: Text(
                          status,
                          key: ValueKey(status),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 92),
                      child: _failed
                          ? Column(
                              children: [
                                const Text(
                                  '请检查网络，或重试以切换线路',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: _muted, fontSize: 14),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed: widget.onRetry,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF096BC4),
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size(144, 48),
                                  ),
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('重新连接'),
                                ),
                              ],
                            )
                          : Padding(
                              padding: const EdgeInsets.only(bottom: 89),
                              child: SizedBox(
                                width: 100,
                                child: LinearProgressIndicator(
                                  value: reduced ? 0.4 : null,
                                  minHeight: 3,
                                  borderRadius: BorderRadius.circular(8),
                                  color: _blue,
                                  backgroundColor: const Color(0xFFD9E9FB),
                                ),
                              ),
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

class _LaunchRings extends CustomPainter {
  _LaunchRings(this.motion, {required this.active}) : super(repaint: motion);

  final Animation<double> motion;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final track = Paint()
      ..color = const Color(0xFFDAEAFB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(center, 67, track);
    canvas.drawCircle(center, 88, track);
    if (!active) return;

    final angle = motion.value * math.pi * 2 - math.pi / 2;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 88),
      angle - 0.9,
      0.9,
      false,
      Paint()
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: 0.9,
          colors: const [Color(0x00087DE6), _blue],
          transform: GradientRotation(angle - 0.9),
        ).createShader(Rect.fromCircle(center: center, radius: 88))
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2,
    );
    final tip = center + Offset(math.cos(angle), math.sin(angle)) * 88;
    canvas.drawCircle(tip, 4, Paint()..color = _blue);
  }

  @override
  bool shouldRepaint(covariant _LaunchRings oldDelegate) =>
      oldDelegate.active != active || oldDelegate.motion != motion;
}
