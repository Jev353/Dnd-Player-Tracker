import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Snaps a scene position to the center of the grid cell containing it.
Offset snapToCellCenter(Offset p, double gridSize) => Offset(
  (p.dx / gridSize).floorToDouble() * gridSize + gridSize / 2,
  (p.dy / gridSize).floorToDouble() * gridSize + gridSize / 2,
);

/// Distance between two cell centers in grid squares. Diagonals count as one
/// square (the standard 5e rule).
int measureSquares(Offset a, Offset b, double gridSize) {
  if (gridSize <= 0) return 0;
  final dx = (a.dx - b.dx).abs() / gridSize;
  final dy = (a.dy - b.dy).abs() / gridSize;
  return math.max(dx, dy).round();
}

/// Label for a measured distance: feet on battle maps (5 ft per square),
/// otherwise the total number of squares.
String measureLabel(int squares, {required bool battle}) {
  if (battle) return '${squares * 5} ft';
  return squares == 1 ? '1 square' : '$squares squares';
}

/// Draws the ruler line between [start] and [end] with its distance label.
/// Sizes are divided by the viewer scale so they stay readable when zoomed.
class MeasurePainter extends CustomPainter {
  MeasurePainter({
    required this.start,
    required this.end,
    required this.label,
    required this.transform,
  }) : super(repaint: transform);

  final Offset start;
  final Offset end;
  final String label;
  final TransformationController transform;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = transform.value.getMaxScaleOnAxis();
    final line = Paint()
      ..color = const Color(0xFFFFD54F)
      ..strokeWidth = 3 / scale
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(start, end, line);
    final dot = Paint()..color = const Color(0xFFFFD54F);
    canvas.drawCircle(start, 5 / scale, dot);
    canvas.drawCircle(end, 5 / scale, dot);

    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white,
          fontSize: 16 / scale,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final mid = (start + end) / 2;
    final pad = 6 / scale;
    final box = Rect.fromCenter(
      center: mid - Offset(0, 18 / scale),
      width: tp.width + pad * 2,
      height: tp.height + pad,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(6 / scale)),
      Paint()..color = const Color(0xCC000000),
    );
    tp.paint(canvas, box.center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(MeasurePainter old) =>
      old.start != start || old.end != end || old.label != label;
}

/// An expanding, fading ring that marks a ping. Place it at the ping's scene
/// position; it animates once over [duration].
class PingRing extends StatelessWidget {
  const PingRing({
    super.key,
    required this.color,
    required this.radius,
    required this.duration,
    this.name = '',
  });

  final Color color;
  final double radius;
  final Duration duration;
  final String name;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      builder: (context, t, _) {
        final size = radius * 2;
        return SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              for (final phase in const [0.0, 0.35])
                Builder(
                  builder: (_) {
                    final p = ((t - phase) / (1 - phase)).clamp(0.0, 1.0);
                    final d = size * (0.15 + 0.85 * p);
                    return Container(
                      width: d,
                      height: d,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color.withValues(alpha: (1 - p) * 0.9),
                          width: 4,
                        ),
                      ),
                    );
                  },
                ),
              Container(
                width: radius * 0.25,
                height: radius * 0.25,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: (1 - t) * 0.9),
                ),
              ),
              if (name.isNotEmpty)
                Positioned(
                  top: size,
                  child: Opacity(
                    opacity: (1 - t).clamp(0.0, 1.0),
                    child: Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        shadows: [Shadow(blurRadius: 4)],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
