import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class FloatingHeartsBackground extends StatefulWidget {
  final Widget child;
  final double opacityMultiplier;

  const FloatingHeartsBackground({
    super.key,
    required this.child,
    this.opacityMultiplier = 1.0,
  });

  @override
  State<FloatingHeartsBackground> createState() => _FloatingHeartsBackgroundState();
}

class _FloatingHeartsBackgroundState extends State<FloatingHeartsBackground>
    with SingleTickerProviderStateMixin {
  late Ticker _ticker;
  Duration _lastElapsed = Duration.zero;
  final Random _random = Random();
  final List<_Heart> _hearts = [];
  final ValueNotifier<int> _paintNotifier = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();

    // Initialize 15 staggered hearts evenly across the screen height
    for (int i = 0; i < 15; i++) {
      _hearts.add(_Heart(
        x: _random.nextDouble(),
        y: (i / 15.0) + (_random.nextDouble() * 0.05 - 0.025),
        speed: 0.035 + _random.nextDouble() * 0.045,
        size: 10 + _random.nextDouble() * 20,
        opacityOffset: _random.nextDouble() * 2 * pi,
        phase: _random.nextDouble() * 2 * pi,
      ));
    }

    _ticker = createTicker((elapsed) {
      if (_lastElapsed == Duration.zero) {
        _lastElapsed = elapsed;
        return;
      }
      final double dt = (elapsed - _lastElapsed).inMicroseconds / 1000000.0;
      _lastElapsed = elapsed;

      // Cap delta time to avoid jumps on resume or lag spikes
      final double safeDt = dt.clamp(0.0, 0.05);

      for (var heart in _hearts) {
        heart.y -= heart.speed * safeDt;
        heart.phase += safeDt * 1.6;

        // Individual continuous respawn when a heart floats off the top
        if (heart.y < -0.06) {
          heart.y = 1.05 + _random.nextDouble() * 0.05;
          heart.x = _random.nextDouble();
          heart.speed = 0.035 + _random.nextDouble() * 0.045;
        }
      }

      if (mounted) {
        _paintNotifier.value++;
      }
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _paintNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _HeartsPainter(
                  hearts: _hearts,
                  opacityMultiplier: widget.opacityMultiplier,
                  repaint: _paintNotifier,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Heart {
  double x;
  double y;
  double speed;
  final double size;
  final double opacityOffset;
  double phase;

  _Heart({
    required this.x,
    required this.y,
    required this.speed,
    required this.size,
    required this.opacityOffset,
    required this.phase,
  });
}

class _HeartsPainter extends CustomPainter {
  final List<_Heart> hearts;
  final double opacityMultiplier;

  _HeartsPainter({
    required this.hearts,
    required this.opacityMultiplier,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    for (var heart in hearts) {
      // Gentle horizontal swaying
      final double currentX = heart.x + sin(heart.phase + heart.opacityOffset) * 0.02;

      // Smooth vertical edge fading at top and bottom
      double edgeFade = 1.0;
      if (heart.y > 0.88) {
        edgeFade = ((1.05 - heart.y) / 0.17).clamp(0.0, 1.0);
      } else if (heart.y < 0.12) {
        edgeFade = ((heart.y + 0.06) / 0.18).clamp(0.0, 1.0);
      }

      // Gentle pulsing opacity
      final double baseOpacity = 0.20 + sin(heart.phase * 2 + heart.opacityOffset) * 0.15;
      final double opacity = (baseOpacity * edgeFade * opacityMultiplier).clamp(0.0, 1.0);

      paint.color = Colors.white.withOpacity(opacity);

      _drawHeart(
        canvas,
        paint,
        currentX * size.width,
        heart.y * size.height,
        heart.size,
      );
    }
  }

  void _drawHeart(Canvas canvas, Paint paint, double x, double y, double size) {
    final path = Path();
    path.moveTo(x, y + size / 4);
    path.cubicTo(
      x - size, y - size / 2,
      x - size / 2, y - size,
      x, y - size / 3,
    );
    path.cubicTo(
      x + size / 2, y - size,
      x + size, y - size / 2,
      x, y + size / 4,
    );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _HeartsPainter oldDelegate) =>
      oldDelegate.opacityMultiplier != opacityMultiplier;
}
