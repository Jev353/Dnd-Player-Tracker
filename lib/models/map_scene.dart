import 'dart:ui' show Rect;

import 'fog_edit.dart';
import 'json_helpers.dart';
import 'map_layer.dart';
import 'map_token.dart';

export 'fog_edit.dart' show FogEdit;

enum MapCategory { world, town, battle }

class MapScene {
  MapScene({
    String? id,
    this.name = 'New Map',
    this.category = MapCategory.world,
    this.imageUrl = '',
    this.gridEnabled = false,
    this.gridSize = 50.0,
    List<MapToken>? tokens,
    List<List<Map<String, double>>>? fogPolygons,
    List<MapLayer>? layers,
    this.activeLayerId = baseLayerId,
    this.fogEnabled = false,
    List<Rect>? revealedRects,
    this.playerRevealedRects = const {},
    List<FogEdit>? fogEdits,
  }) : id = id ?? newId(),
       revealedRects = revealedRects ?? [],
       fogEdits = fogEdits ?? [],
       layers = layers ?? [],
       tokens = tokens ?? [],
       fogPolygons = fogPolygons ?? [];

  /// Id of the implicit base layer, which uses [imageUrl].
  static const String baseLayerId = 'base';

  final String id;
  final String name;
  final MapCategory category;

  /// Local file path or remote URL.
  final String imageUrl;
  final bool gridEnabled;
  final double gridSize;
  final List<MapToken> tokens;

  /// Reserved for future Fog of War: each polygon is a list of {x, y} points.
  final List<List<Map<String, double>>> fogPolygons;

  /// Extra background layers; the base map ([imageUrl]) is always available.
  final List<MapLayer> layers;

  /// The layer players currently see (set when the GM pushes a layer).
  final String activeLayerId;

  /// Fog of War: when true the map is covered except for [revealedRects].
  final bool fogEnabled;

  /// Areas the GM has revealed, in scene coordinates. Each rect is drawn as
  /// an oval, so square rects from the brush appear as circles.
  final List<Rect> revealedRects;

  /// Areas revealed only to one player, keyed by characterId.
  final Map<String, List<Rect>> playerRevealedRects;

  /// Brush strokes made after fog edits began, in the order they were made
  /// (later wins). Applied on top of [revealedRects] / [playerRevealedRects],
  /// which stay as the base layer so older maps load unchanged.
  final List<FogEdit> fogEdits;

  /// [fogEdits] that apply to a viewer, in order: global ones plus the
  /// relevant player's.
  List<FogEdit> fogEditsFor({
    String? characterId,
    String? gmTargetCharacterId,
    required bool isGM,
  }) {
    final key = isGM ? gmTargetCharacterId : characterId;
    return [
      for (final e in fogEdits)
        if (e.target == null || e.target == key) e,
    ];
  }

  /// Rects visible to a viewer: global reveals plus the relevant player's.
  List<Rect> revealedRectsFor({
    String? characterId,
    String? gmTargetCharacterId,
    required bool isGM,
  }) {
    final key = isGM ? gmTargetCharacterId : characterId;
    if (key == null) return revealedRects;
    return [...revealedRects, ...(playerRevealedRects[key] ?? const <Rect>[])];
  }

  static Rect _rectFrom(dynamic r) {
    final m = readMap(r);
    return Rect.fromLTRB(
      readDouble(m['l'], 0),
      readDouble(m['t'], 0),
      readDouble(m['r'], 0),
      readDouble(m['b'], 0),
    );
  }

  static Map<String, double> _rectToJson(Rect r) => {
    'l': r.left,
    't': r.top,
    'r': r.right,
    'b': r.bottom,
  };

  bool hasLayer(String layerId) =>
      layerId == baseLayerId || layers.any((l) => l.id == layerId);

  /// Image for [layerId]; falls back to the base map for unknown ids.
  String imageUrlFor(String layerId) {
    for (final l in layers) {
      if (l.id == layerId) return l.imageUrl;
    }
    return imageUrl;
  }

  static MapCategory _categoryFrom(dynamic v) {
    final s = readString(v, '');
    for (final c in MapCategory.values) {
      if (c.name == s) return c;
    }
    return MapCategory.world;
  }

  factory MapScene.fromJson(Map<String, dynamic> json) {
    return MapScene(
      id: json['id'] == null ? null : readString(json['id'], ''),
      name: readString(json['name'], 'New Map'),
      category: _categoryFrom(json['category']),
      imageUrl: readString(json['imageUrl'], ''),
      gridEnabled: readBool(json['gridEnabled'], false),
      gridSize: readDouble(json['gridSize'], 50.0),
      tokens: readList(
        json['tokens'],
      ).map((t) => MapToken.fromJson(readMap(t))).toList(),
      fogPolygons: readList(json['fogPolygons'])
          .map(
            (poly) => readList(poly).map((pt) {
              final m = readMap(pt);
              return <String, double>{
                'x': readDouble(m['x'], 0),
                'y': readDouble(m['y'], 0),
              };
            }).toList(),
          )
          .toList(),
      layers: readList(
        json['layers'],
      ).map((l) => MapLayer.fromJson(readMap(l))).toList(),
      activeLayerId: readString(json['activeLayerId'], baseLayerId),
      fogEnabled: readBool(json['fogEnabled'], false),
      revealedRects: readList(json['revealedRects']).map(_rectFrom).toList(),
      playerRevealedRects: {
        for (final e in readMap(json['playerRevealedRects']).entries)
          e.key.toString(): readList(e.value).map(_rectFrom).toList(),
      },
      fogEdits: readList(json['fogEdits']).map(FogEdit.fromJson).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category.name,
    'imageUrl': imageUrl,
    'gridEnabled': gridEnabled,
    'gridSize': gridSize,
    'tokens': tokens.map((t) => t.toJson()).toList(),
    'fogPolygons': fogPolygons
        .map((poly) => poly.map((pt) => Map<String, double>.of(pt)).toList())
        .toList(),
    'layers': layers.map((l) => l.toJson()).toList(),
    'activeLayerId': activeLayerId,
    'fogEnabled': fogEnabled,
    'revealedRects': revealedRects.map(_rectToJson).toList(),
    'playerRevealedRects': {
      for (final e in playerRevealedRects.entries)
        e.key: e.value.map(_rectToJson).toList(),
    },
    if (fogEdits.isNotEmpty) 'fogEdits': fogEdits.map((e) => e.toJson()).toList(),
  };

  MapScene copyWith({
    String? id,
    String? name,
    MapCategory? category,
    String? imageUrl,
    bool? gridEnabled,
    double? gridSize,
    List<MapToken>? tokens,
    List<List<Map<String, double>>>? fogPolygons,
    List<MapLayer>? layers,
    String? activeLayerId,
    bool? fogEnabled,
    List<Rect>? revealedRects,
    Map<String, List<Rect>>? playerRevealedRects,
    List<FogEdit>? fogEdits,
  }) => MapScene(
    id: id ?? this.id,
    name: name ?? this.name,
    category: category ?? this.category,
    imageUrl: imageUrl ?? this.imageUrl,
    gridEnabled: gridEnabled ?? this.gridEnabled,
    gridSize: gridSize ?? this.gridSize,
    tokens: tokens ?? this.tokens,
    fogPolygons: fogPolygons ?? this.fogPolygons,
    layers: layers ?? this.layers,
    activeLayerId: activeLayerId ?? this.activeLayerId,
    fogEnabled: fogEnabled ?? this.fogEnabled,
    revealedRects: revealedRects ?? this.revealedRects,
    playerRevealedRects: playerRevealedRects ?? this.playerRevealedRects,
    fogEdits: fogEdits ?? this.fogEdits,
  );
}
