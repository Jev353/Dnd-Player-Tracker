import 'dart:io';

import 'package:flutter/material.dart';

import '../../models/fog_edit.dart' show isPointRevealed;
import '../../models/map_scene.dart';
import '../../models/map_token.dart';
import '../../models/ping_event.dart';
import '../../state/map_controller.dart';
import 'fog_of_war_painter.dart';
import 'grid_painter.dart';
import 'map_overlays.dart';

/// Parses '#RRGGBB' (or 'RRGGBB'); falls back to the theme gold.
Color parseHexColor(String hex) {
  final cleaned = hex.replaceAll('#', '').trim();
  final value = int.tryParse(
    cleaned.length == 6 ? 'FF$cleaned' : cleaned,
    radix: 16,
  );
  return value == null ? const Color(0xFFD4AF37) : Color(value);
}

/// True when [token] sits under fog (its center is outside every revealed
/// area). A player's own token is never treated as fogged. Shared by the
/// canvas and the initiative list so fog can't be bypassed by either.
bool isTokenFogged(
  MapScene scene,
  MapToken token, {
  required String? currentCharacterId,
  required String? gmTargetCharacterId,
  required bool isGM,
}) {
  if (!scene.fogEnabled) return false;
  final own =
      token.characterId != null && token.characterId == currentCharacterId;
  if (own) return false;
  final half = scene.gridSize * token.size / 2;
  final center = Offset(token.x + half, token.y + half);
  final rects = scene.revealedRectsFor(
    characterId: currentCharacterId,
    gmTargetCharacterId: gmTargetCharacterId,
    isGM: isGM,
  );
  // Revealed areas are drawn as ovals inscribed in their rects; cover
  // strokes made later put fog back over them.
  final edits = scene.fogEditsFor(
    characterId: currentCharacterId,
    gmTargetCharacterId: gmTargetCharacterId,
    isGM: isGM,
  );
  return !isPointRevealed(center, rects, edits);
}

String _initials(String label) {
  final parts = label.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  return parts.take(2).map((p) => p[0].toUpperCase()).join();
}

/// Pan/zoom map surface: background, grid, then draggable tokens.
class MapCanvas extends StatefulWidget {
  const MapCanvas({
    super.key,
    required this.scene,
    required this.mapController,
    required this.currentCharacterId,
    this.onTokenMenu,
    this.revealMode = false,
    this.coverMode = false,
    this.measureMode = false,
    this.pingerName = '',
    this.playerHp,
  });

  /// Looks up a player character's (current, max) HP by character id, or null
  /// when unknown. Player HP is shown to everyone; monster HP only to the GM.
  final ({int current, int max})? Function(String characterId)? playerHp;

  /// Ruler tool: dragging measures distance (only used when the grid is on).
  final bool measureMode;

  /// Name shown on pings this client sends.
  final String pingerName;

  /// GM "Reveal Area" brush: dragging on the map clears fog.
  final bool revealMode;

  /// GM "Cover Area" brush: dragging on the map puts fog back.
  final bool coverMode;

  final MapScene scene;
  final MapController mapController;
  final String? currentCharacterId;

  /// GM context menu hook (right-click / long-press) with global position.
  final void Function(MapToken token, Offset globalPosition)? onTokenMenu;

  @override
  State<MapCanvas> createState() => _MapCanvasState();
}

class _MapCanvasState extends State<MapCanvas> {
  final TransformationController _transform = TransformationController();
  Offset? _measureStart;
  Offset? _measureEnd;

  /// A GM fog brush (reveal or cover) is active and owns the drag.
  bool get _brushing =>
      (widget.revealMode || widget.coverMode) &&
      widget.mapController.isGM &&
      widget.scene.fogEnabled;

  bool get _measuring => widget.measureMode && widget.scene.gridEnabled;

  @override
  void didUpdateWidget(MapCanvas old) {
    super.didUpdateWidget(old);
    if (!_measuring) {
      _measureStart = null;
      _measureEnd = null;
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 1600,
      height: 1200,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.4),
          width: 2,
        ),
      ),
      child: Text(
        widget.scene.name,
        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          color: scheme.primary.withValues(alpha: 0.3),
        ),
      ),
    );
  }

  Widget _background(BuildContext context) {
    final url = widget.mapController.shownImageUrl(widget.scene).trim();
    if (url.isEmpty) return _placeholder(context);
    final isRemote = url.startsWith('http://') || url.startsWith('https://');
    Widget error(BuildContext c, Object e, StackTrace? s) => _placeholder(c);
    return isRemote
        ? Image.network(url, errorBuilder: error)
        : Image.file(File(url), errorBuilder: error);
  }

  void _drag(MapToken token, Offset delta) {
    // The delta is reported in the token's local (scene) coordinates, which
    // already account for the InteractiveViewer's zoom; do not rescale it.
    widget.mapController.moveTokenBy(
      token.id,
      delta.dx,
      delta.dy,
      currentCharacterId: widget.currentCharacterId,
    );
  }

  /// True when [token] sits under fog (its center is outside every revealed
  /// area). Players must get no tooltip or hit-testing for such tokens.
  /// A player's own token is never treated as fogged.
  bool _isFogged(MapScene scene, MapToken token) => isTokenFogged(
    scene,
    token,
    currentCharacterId: widget.currentCharacterId,
    gmTargetCharacterId: widget.mapController.fogTargetCharacterId,
    isGM: widget.mapController.isGM,
  );

  /// HP to show under [token], or null for none. Player tokens use the live
  /// character sheet and show to everyone; monsters use the token's own HP
  /// and show to the GM only.
  ({int current, int max})? _hpFor(MapToken token) {
    final charId = token.characterId;
    if (charId != null) return widget.playerHp?.call(charId);
    final max = token.maxHp;
    if (!widget.mapController.isGM || max == null || max <= 0) return null;
    return (current: token.hp ?? max, max: max);
  }

  Widget _hpBar(({int current, int max}) value) {
    final max = value.max < 1 ? 1 : value.max;
    final hp = value.current.clamp(0, max);
    final frac = hp / max;
    final barColor = frac > 0.5
        ? Colors.green
        : (frac > 0.25 ? Colors.orange : Colors.red);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: barColor, width: 1.5),
      ),
      child: Text(
        '$hp/$max',
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
        style: TextStyle(
          color: barColor,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _tokenWidget(BuildContext context, MapToken token) {
    final scene = widget.scene;
    final mc = widget.mapController;
    final diameter = scene.gridSize * token.size;
    final color = parseHexColor(token.colorHex);
    final canMove =
        mc.isGM ||
        (token.characterId != null &&
            token.characterId == widget.currentCharacterId);
    final ghost = !token.visibleToPlayers;
    final menu = mc.isGM ? widget.onTokenMenu : null;

    return Positioned(
      key: ValueKey(token.id),
      left: token.x,
      top: token.y,
      child: GestureDetector(
        onPanStart: canMove
            ? (_) => mc.beginTokenDrag(
                token.id,
                currentCharacterId: widget.currentCharacterId,
              )
            : null,
        onPanUpdate: canMove ? (d) => _drag(token, d.delta) : null,
        onPanEnd: canMove
            ? (_) {
                if (scene.gridEnabled) mc.snapTokenToGrid(token.id);
                mc.endTokenDrag();
              }
            : null,
        onPanCancel: canMove ? mc.endTokenDrag : null,
        onLongPressStart: menu == null
            ? null
            : (d) => menu(token, d.globalPosition),
        onSecondaryTapUp: menu == null
            ? null
            : (d) => menu(token, d.globalPosition),
        child: Tooltip(
          message: token.label,
          child: Opacity(
            opacity: ghost ? 0.5 : 1,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: diameter,
                  height: diameter,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: 0.25),
                    border: Border.all(color: color, width: 3),
                  ),
                  child: Text(
                    _initials(token.label),
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: (diameter * 0.35).clamp(10, 48).toDouble(),
                      shadows: const [Shadow(blurRadius: 3)],
                    ),
                  ),
                ),
                // Player HP: everyone. Monster HP: GM only (see _hpFor).
                if (_hpFor(token) case final value?)
                  // Exactly as wide as the token, hanging just below it. The
                  // badge keeps its full size when it fits and scales down
                  // (never up) when it is wider than the token, so it is
                  // never clipped and never wider than the token circle.
                  Positioned(
                    left: 0,
                    width: diameter,
                    top: diameter - 4,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topCenter,
                      child: _hpBar(value),
                    ),
                  ),
                if (ghost)
                  const Positioned(
                    right: -2,
                    top: -2,
                    child: Icon(Icons.visibility_off, size: 16),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scene = widget.scene;
    final mc = widget.mapController;
    final tokens = scene.tokens.where(
      (t) => mc.isGM || (t.visibleToPlayers && !_isFogged(scene, t)),
    );
    return InteractiveViewer(
      transformationController: _transform,
      // The brush needs the drag; zooming still works while revealing.
      panEnabled: !_brushing && !_measuring,
      constrained: false,
      minScale: 0.1,
      maxScale: 4.0,
      boundaryMargin: const EdgeInsets.all(400),
      child: Stack(
        children: [
          _background(context),
          if (scene.gridEnabled)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: GridPainter(
                    gridSize: scene.gridSize,
                    transform: _transform,
                  ),
                ),
              ),
            ),
          // Ping: long-press or right-click empty map. Below the tokens so
          // token drags and the GM token menu keep working.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onLongPressStart: (d) => _ping(d.localPosition),
              onSecondaryTapUp: (d) => _ping(d.localPosition),
            ),
          ),
          for (final token in tokens) _tokenWidget(context, token),
          // Layer 4: Fog of War. Above the tokens so players cannot see
          // tokens standing in fogged areas; ignores pointer events.
          if (scene.fogEnabled)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: FogOfWarPainter(
                    revealedRects: scene.revealedRectsFor(
                      characterId: widget.currentCharacterId,
                      gmTargetCharacterId: mc.fogTargetCharacterId,
                      isGM: mc.isGM,
                    ),
                    isGM: mc.isGM,
                    edits: scene.fogEditsFor(
                      characterId: widget.currentCharacterId,
                      gmTargetCharacterId: mc.fogTargetCharacterId,
                      isGM: mc.isGM,
                    ),
                  ),
                ),
              ),
            ),
          // GM brush: captures drags while in reveal mode.
          if (_brushing)
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.precise,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _reveal(d.localPosition),
                  onPanStart: (d) => _reveal(d.localPosition),
                  onPanUpdate: (d) => _reveal(d.localPosition),
                  onPanEnd: (_) => mc.endReveal(),
                  onPanCancel: mc.endReveal,
                  onTapUp: (_) => mc.endReveal(),
                ),
              ),
            ),
          // Pings render above the fog so everyone sees them.
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<List<PingEvent>>(
                valueListenable: mc.pings,
                builder: (context, pings, _) {
                  final r = scene.gridSize * 1.5;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final p in pings)
                        Positioned(
                          key: ValueKey(p.id),
                          left: p.x - r,
                          top: p.y - r,
                          child: PingRing(
                            color: parseHexColor(p.colorHex),
                            radius: r,
                            duration: MapController.pingDuration,
                            name: p.senderName,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          // Ruler: only on gridded maps; local to this client.
          if (_measuring)
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.precise,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) => setState(() {
                    _measureStart = snapToCellCenter(
                      d.localPosition,
                      scene.gridSize,
                    );
                    _measureEnd = _measureStart;
                  }),
                  onPanUpdate: (d) => setState(
                    () => _measureEnd = snapToCellCenter(
                      d.localPosition,
                      scene.gridSize,
                    ),
                  ),
                  child: _measureStart == null || _measureEnd == null
                      ? null
                      : CustomPaint(
                          painter: MeasurePainter(
                            start: _measureStart!,
                            end: _measureEnd!,
                            transform: _transform,
                            label: measureLabel(
                              measureSquares(
                                _measureStart!,
                                _measureEnd!,
                                scene.gridSize,
                              ),
                              battle: scene.category == MapCategory.battle,
                            ),
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _ping(Offset scenePosition) {
    widget.mapController.sendPing(
      scenePosition,
      senderName: widget.pingerName,
      colorHex: widget.mapController.isGM ? '#E57373' : '#D4AF37',
    );
  }

  /// Reveals a circle under the brush using the GM's chosen brush size.
  void _reveal(Offset scenePosition) {
    if (widget.coverMode) {
      widget.mapController.coverArea(scenePosition);
    } else {
      widget.mapController.revealArea(scenePosition);
    }
  }
}
