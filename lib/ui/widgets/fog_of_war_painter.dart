import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/fog_edit.dart';

/// Covers the map in fog and punches holes for [revealedRects].
///
/// Players get fully opaque black fog; the GM gets translucent fog so hidden areas
/// and monsters remain visible to them.
///
/// [edits] are brush strokes applied after [revealedRects], in order: a reveal
/// stroke cuts a hole, a cover stroke puts fog back (later strokes win).
class FogOfWarPainter extends CustomPainter {
  const FogOfWarPainter({
    required this.revealedRects,
    required this.isGM,
    this.edits = const [],
  });

  final List<Rect> revealedRects;
  final List<FogEdit> edits;
  final bool isGM;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    // Players get solid black: nothing underneath may show through.
    final fogColor = isGM ? Colors.black.withValues(alpha: 0.55) : Colors.black;
    // The clear blend mode only cuts through the fog if both are drawn in
    // their own layer; otherwise it would erase the map underneath.
    canvas.saveLayer(bounds, Paint());
    canvas.drawRect(bounds, Paint()..color = fogColor);
    final clear = Paint()
      ..blendMode = BlendMode.clear
      ..isAntiAlias = true;
    for (final r in revealedRects) {
      canvas.drawOval(r, clear);
    }
    // BlendMode.src replaces what is there with the fog color, so
    // overlapping cover strokes never darken the GM's translucent fog.
    final recover = Paint()
      ..color = fogColor
      ..blendMode = BlendMode.src
      ..isAntiAlias = true;
    for (final e in edits) {
      canvas.drawOval(e.rect, e.cover ? recover : clear);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FogOfWarPainter old) =>
      old.isGM != isGM ||
      !listEquals(old.revealedRects, revealedRects) ||
      !listEquals(old.edits, edits);
}
