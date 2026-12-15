import 'package:dnd_tracker/models/fog_edit.dart';
import 'package:dnd_tracker/models/map_scene.dart';
import 'package:dnd_tracker/models/map_token.dart';
import 'package:dnd_tracker/state/map_controller.dart';
import 'package:dnd_tracker/ui/widgets/map_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MapController gmWithScene() {
  final mc = MapController();
  mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
  mc.addScene(MapScene(name: 'Test'));
  mc.setFogEnabled(true);
  return mc;
}

void main() {
  group('isPointRevealed', () {
    final base = [Rect.fromCircle(center: const Offset(100, 100), radius: 50)];

    test('later strokes win', () {
      const p = Offset(100, 100);
      final cover = FogEdit(
        rect: Rect.fromCircle(center: p, radius: 20),
        cover: true,
      );
      final reveal = FogEdit(
        rect: Rect.fromCircle(center: p, radius: 10),
        cover: false,
      );
      expect(isPointRevealed(p, base, const []), isTrue);
      expect(isPointRevealed(p, base, [cover]), isFalse);
      expect(isPointRevealed(p, base, [cover, reveal]), isTrue);
      expect(isPointRevealed(p, base, [reveal, cover]), isFalse);
    });

    test('only the covered part is re-hidden', () {
      final cover = FogEdit(
        rect: Rect.fromCircle(center: const Offset(100, 100), radius: 10),
        cover: true,
      );
      expect(isPointRevealed(const Offset(100, 100), base, [cover]), isFalse);
      expect(isPointRevealed(const Offset(140, 100), base, [cover]), isTrue);
    });
  });

  group('scene JSON', () {
    test('fogEdits round-trip and old scenes load without them', () {
      final s = MapScene(
        fogEnabled: true,
        fogEdits: [
          FogEdit(rect: const Rect.fromLTRB(1, 2, 3, 4), cover: true),
          FogEdit(
            rect: const Rect.fromLTRB(5, 6, 7, 8),
            cover: false,
            target: 'c1',
          ),
        ],
      );
      final back = MapScene.fromJson(s.toJson());
      expect(back.fogEdits, s.fogEdits);
      expect(back.fogEdits.last.target, 'c1');

      final old = MapScene.fromJson({'id': 'x', 'fogEnabled': true});
      expect(old.fogEdits, isEmpty);
      expect(MapScene(name: 'n').toJson().containsKey('fogEdits'), isFalse);
    });

    test("fogEditsFor keeps global edits plus the viewer's own", () {
      FogEdit edit(double s, String? target) => FogEdit(
        rect: Rect.fromLTRB(0, 0, s, s),
        cover: true,
        target: target,
      );
      final s = MapScene(fogEdits: [edit(1, null), edit(2, 'a'), edit(3, 'b')]);
      expect(s.fogEditsFor(characterId: 'a', isGM: false), hasLength(2));
      expect(s.fogEditsFor(characterId: null, isGM: false), hasLength(1));
      expect(
        s.fogEditsFor(gmTargetCharacterId: 'b', isGM: true),
        hasLength(2),
      );
    });
  });

  group('controller', () {
    test('cover is GM only and needs fog on', () {
      final mc = gmWithScene();
      mc.coverArea(const Offset(50, 50), 30);
      expect(mc.activeScene!.fogEdits, hasLength(1));
      mc.endReveal();

      mc.isGM = false;
      mc.coverArea(const Offset(500, 500), 30);
      expect(mc.activeScene!.fogEdits, hasLength(1));

      mc.isGM = true;
      mc.setFogEnabled(false);
      mc.coverArea(const Offset(500, 500), 30);
      expect(mc.activeScene!.fogEdits, hasLength(1));
      mc.dispose();
    });

    test('reveals before any cover stay in the original lists', () {
      final mc = gmWithScene();
      mc.revealArea(const Offset(50, 50), 30);
      mc.endReveal();
      expect(mc.activeScene!.revealedRects, hasLength(1));
      expect(mc.activeScene!.fogEdits, isEmpty);

      mc.coverArea(const Offset(50, 50), 30);
      mc.endReveal();
      // After a cover stroke, reveals join the ordered list so they win.
      mc.revealArea(const Offset(50, 50), 10);
      mc.endReveal();
      expect(mc.activeScene!.revealedRects, hasLength(1));
      expect(mc.activeScene!.fogEdits.map((e) => e.cover), [true, false]);
      mc.dispose();
    });

    test('a cover stroke follows the Reveal To target', () {
      final mc = gmWithScene();
      mc.setFogTargetCharacterId('p1');
      mc.coverArea(const Offset(50, 50), 30);
      mc.endReveal();
      expect(mc.activeScene!.fogEdits.single.target, 'p1');
      mc.dispose();
    });

    test('resets clear the matching edits', () {
      final mc = gmWithScene();
      mc.coverArea(const Offset(50, 50), 30); // global
      mc.endReveal();
      mc.setFogTargetCharacterId('p1');
      mc.coverArea(const Offset(300, 300), 30); // player p1
      mc.endReveal();
      expect(mc.activeScene!.fogEdits, hasLength(2));

      mc.resetTargetFog(); // p1 only
      expect(mc.activeScene!.fogEdits.single.target, isNull);

      mc.setFogTargetCharacterId(null);
      mc.resetTargetFog(); // global
      expect(mc.activeScene!.fogEdits, isEmpty);

      mc.coverArea(const Offset(50, 50), 30);
      mc.endReveal();
      mc.resetFog();
      expect(mc.activeScene!.fogEdits, isEmpty);
      mc.dispose();
    });
  });

  testWidgets('a re-covered token disappears for players', (tester) async {
    final mc = gmWithScene();
    mc.addToken(MapToken(label: 'Secret Dragon', x: 400, y: 400));
    mc.revealArea(const Offset(425, 425), 100);
    mc.endReveal();

    Future<void> showAsPlayer() async {
      mc.isGM = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapCanvas(
              scene: mc.activeScene!,
              mapController: mc,
              currentCharacterId: null,
            ),
          ),
        ),
      );
    }

    await showAsPlayer();
    expect(find.text('SD'), findsOneWidget);

    mc.isGM = true;
    mc.coverArea(const Offset(425, 425), 100);
    mc.endReveal();
    await showAsPlayer();
    await tester.pump();
    expect(find.text('SD'), findsNothing);

    mc.isGM = true;
    mc.revealArea(const Offset(425, 425), 100);
    mc.endReveal();
    await showAsPlayer();
    await tester.pump();
    expect(find.text('SD'), findsOneWidget);
    mc.dispose();
  });
}

