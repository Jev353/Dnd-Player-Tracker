import 'json_helpers.dart';

double readDouble(dynamic v, double fallback) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? fallback;
  return fallback;
}

/// A single piece (character or NPC/monster) placed on a [MapScene].
class MapToken {
  MapToken({
    String? id,
    this.characterId,
    this.label = '',
    this.x = 0,
    this.y = 0,
    this.size = 1.0,
    this.colorHex = '#D4AF37',
    this.visibleToPlayers = true,
    this.hp,
    this.maxHp,
    this.initiative,
    this.initiativeAt,
  }) : id = id ?? newId();

  final String id;
  final String? characterId;
  final String label;
  final double x;
  final double y;
  final double size;
  final String colorHex;
  final bool visibleToPlayers;

  /// Current / maximum hit points. Null when the token has no HP tracked.
  /// Only the GM's UI shows these (UI-level hiding, not a security boundary).
  final int? hp;
  final int? maxHp;

  /// Initiative roll entered by the player/GM (null = not entered). Shown in
  /// the battle-map initiative list; no turn tracking.
  final int? initiative;

  /// When [initiative] was entered (microseconds since epoch). Breaks ties:
  /// whoever entered first sorts first.
  final int? initiativeAt;

  factory MapToken.fromJson(Map<String, dynamic> json) {
    final charId = json['characterId'];
    return MapToken(
      id: json['id'] == null ? null : readString(json['id'], ''),
      characterId: charId == null ? null : readString(charId, ''),
      label: readString(json['label'], ''),
      x: readDouble(json['x'], 0),
      y: readDouble(json['y'], 0),
      size: readDouble(json['size'], 1.0),
      colorHex: readString(json['colorHex'], '#D4AF37'),
      visibleToPlayers: readBool(json['visibleToPlayers'], true),
      hp: json['hp'] == null ? null : readInt(json['hp'], 0),
      maxHp: json['maxHp'] == null ? null : readInt(json['maxHp'], 0),
      initiative: json['initiative'] == null
          ? null
          : readInt(json['initiative'], 0),
      initiativeAt: json['initiativeAt'] == null
          ? null
          : readInt(json['initiativeAt'], 0),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'characterId': characterId,
    'label': label,
    'x': x,
    'y': y,
    'size': size,
    'colorHex': colorHex,
    'visibleToPlayers': visibleToPlayers,
    if (hp != null) 'hp': hp,
    if (maxHp != null) 'maxHp': maxHp,
    if (initiative != null) 'initiative': initiative,
    if (initiativeAt != null) 'initiativeAt': initiativeAt,
  };

  MapToken copyWith({
    String? id,
    String? characterId,
    String? label,
    double? x,
    double? y,
    double? size,
    String? colorHex,
    bool? visibleToPlayers,
    int? hp,
    int? maxHp,
    bool clearHp = false,
    int? initiative,
    int? initiativeAt,
    bool clearInitiative = false,
  }) => MapToken(
    id: id ?? this.id,
    characterId: characterId ?? this.characterId,
    label: label ?? this.label,
    x: x ?? this.x,
    y: y ?? this.y,
    size: size ?? this.size,
    colorHex: colorHex ?? this.colorHex,
    visibleToPlayers: visibleToPlayers ?? this.visibleToPlayers,
    hp: clearHp ? null : (hp ?? this.hp),
    maxHp: clearHp ? null : (maxHp ?? this.maxHp),
    initiative: clearInitiative ? null : (initiative ?? this.initiative),
    initiativeAt: clearInitiative ? null : (initiativeAt ?? this.initiativeAt),
  );
}
