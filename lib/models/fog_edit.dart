import 'dart:ui' show Offset, Rect;

import 'json_helpers.dart';
import 'map_token.dart' show readDouble;

/// One fog brush stroke made after fog editing began: either revealing or
/// re-covering an oval area. Strokes are applied in order, so a later stroke
/// overrides an earlier one. [target] is the characterId the stroke applies
/// to, or null for everyone.
class FogEdit {
  const FogEdit({required this.rect, required this.cover, this.target});

  /// Brush area in scene coordinates (drawn as the oval inscribed in it).
  final Rect rect;

  /// True = put fog back, false = reveal.
  final bool cover;
  final String? target;

  factory FogEdit.fromJson(dynamic raw) {
    final m = readMap(raw);
    final t = m['target'];
    return FogEdit(
      rect: Rect.fromLTRB(
        readDouble(m['l'], 0),
        readDouble(m['t'], 0),
        readDouble(m['r'], 0),
        readDouble(m['b'], 0),
      ),
      cover: readBool(m['cover'], true),
      target: t == null ? null : readString(t, ''),
    );
  }

  Map<String, dynamic> toJson() => {
    'l': rect.left,
    't': rect.top,
    'r': rect.right,
    'b': rect.bottom,
    'cover': cover,
    if (target != null) 'target': target,
  };

  @override
  bool operator ==(Object other) =>
      other is FogEdit &&
      other.rect == rect &&
      other.cover == cover &&
      other.target == target;

  @override
  int get hashCode => Object.hash(rect, cover, target);
}

/// True when [p] lies inside the oval inscribed in [r].
bool ovalContains(Rect r, Offset p) {
  final rx = r.width / 2;
  final ry = r.height / 2;
  if (rx <= 0 || ry <= 0) return false;
  final dx = (p.dx - r.center.dx) / rx;
  final dy = (p.dy - r.center.dy) / ry;
  return dx * dx + dy * dy <= 1;
}

/// Whether [p] is revealed: it starts revealed if it is inside any of
/// [baseReveals], then each of [edits] is applied in order (a reveal stroke
/// reveals it, a cover stroke hides it again).
bool isPointRevealed(
  Offset p,
  Iterable<Rect> baseReveals,
  Iterable<FogEdit> edits,
) {
  var revealed = baseReveals.any((r) => ovalContains(r, p));
  for (final e in edits) {
    if (ovalContains(e.rect, p)) revealed = !e.cover;
  }
  return revealed;
}
