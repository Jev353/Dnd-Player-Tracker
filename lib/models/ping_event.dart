import 'json_helpers.dart';
import 'map_token.dart' show readDouble;

/// A short-lived "look here" marker broadcast to everyone on the same scene.
/// Never persisted.
class PingEvent {
  PingEvent({
    String? id,
    required this.sceneId,
    required this.x,
    required this.y,
    this.senderName = '',
    this.colorHex = '#D4AF37',
  }) : id = id ?? newId();

  final String id;
  final String sceneId;

  /// Position in scene coordinates.
  final double x;
  final double y;
  final String senderName;
  final String colorHex;

  factory PingEvent.fromJson(Map<String, dynamic> json) => PingEvent(
    id: json['id'] == null ? null : readString(json['id'], ''),
    sceneId: readString(json['sceneId'], ''),
    x: readDouble(json['x'], 0),
    y: readDouble(json['y'], 0),
    senderName: readString(json['senderName'], ''),
    colorHex: readString(json['colorHex'], '#D4AF37'),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'sceneId': sceneId,
    'x': x,
    'y': y,
    'senderName': senderName,
    'colorHex': colorHex,
  };
}
