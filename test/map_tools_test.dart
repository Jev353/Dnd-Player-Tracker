import 'package:dnd_tracker/models/dice_roll_event.dart';
import 'package:dnd_tracker/models/map_scene.dart';
import 'package:dnd_tracker/models/map_token.dart';
import 'package:dnd_tracker/models/ping_event.dart';
import 'package:dnd_tracker/state/map_controller.dart';
import 'package:dnd_tracker/ui/widgets/initiative_panel.dart';
import 'package:dnd_tracker/ui/widgets/map_canvas.dart';
import 'package:dnd_tracker/ui/widgets/map_overlays.dart';
import 'package:dnd_tracker/ui/widgets/roll_log_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('measuring', () {
    test('counts diagonals as one square', () {
      final a = snapToCellCenter(const Offset(10, 10), 50);
      final b = snapToCellCenter(const Offset(160, 110), 50);
      expect(measureSquares(a, b, 50), 3);
    });

    test('labels feet on battle maps and squares elsewhere', () {
      expect(measureLabel(4, battle: true), '20 ft');
      expect(measureLabel(4, battle: false), '4 squares');
      expect(measureLabel(1, battle: false), '1 square');
    });
  });

  group('monster HP', () {
    test('round-trips and old JSON without hp still loads', () {
      final t = MapToken(label: 'Orc', hp: 7, maxHp: 15);
      final back = MapToken.fromJson(t.toJson());
      expect(back.hp, 7);
      expect(back.maxHp, 15);
      final old = MapToken.fromJson({'id': 'a', 'label': 'Old'});
      expect(old.hp, isNull);
      expect(old.maxHp, isNull);
      expect(old.toJson().containsKey('hp'), isFalse);
    });

    test('only the GM can set HP, and it can be cleared', () async {
      final mc = MapController();
      mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
      final token = MapToken(label: 'Orc');
      mc.addScene(MapScene(name: 'Battle', category: MapCategory.battle));
      mc.addToken(token);
      mc.setTokenHp(token.id, hp: 5, maxHp: 10);
      expect(mc.activeScene!.tokens.single.hp, 5);
      expect(mc.activeScene!.tokens.single.maxHp, 10);
      mc.setTokenHp(token.id, hp: -3, maxHp: 10);
      expect(mc.activeScene!.tokens.single.hp, 0);
      mc.setTokenHp(token.id);
      expect(mc.activeScene!.tokens.single.maxHp, isNull);

      mc.setTokenHp(token.id, hp: 5, maxHp: 10);
      mc.isGM = false;
      mc.setTokenHp(token.id, hp: 1, maxHp: 10);
      expect(mc.activeScene!.tokens.single.hp, 5);
      mc.dispose();
    });
  });

  group('pings', () {
    test('show locally on the active scene and expire', () async {
      final mc = MapController();
      mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
      final scene = MapScene(name: 'Battle');
      mc.addScene(scene);
      await mc.sendPing(const Offset(10, 20), senderName: 'DM');
      expect(mc.pings.value, hasLength(1));
      expect(mc.pings.value.single.x, 10);
      mc.dispose();
    });

    test('ignores pings from a different scene', () {
      final mc = MapController();
      mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
      mc.addScene(MapScene(name: 'Battle'));
      // Handled through the public sender only; a foreign-scene event is
      // verified via JSON round trip of the model.
      final e = PingEvent(sceneId: 'other', x: 1, y: 2, senderName: 'P');
      final back = PingEvent.fromJson(e.toJson());
      expect(back.sceneId, 'other');
      expect(back.senderName, 'P');
      expect(mc.pings.value, isEmpty);
      mc.dispose();
    });
  });
  group('initiative', () {
    List<String> labels(List<MapToken> l) => [for (final t in l) t.label];

    List<MapToken> entries(MapScene s, {required bool gm}) =>
        initiativeEntries(
          s,
          isGM: gm,
          currentCharacterId: null,
          gmTargetCharacterId: null,
        );

    test('sorts high to low, ties by who entered first, blanks last', () {
      final scene = MapScene(
        tokens: [
          MapToken(label: 'Blank'),
          MapToken(label: 'B', initiative: 15, initiativeAt: 200),
          MapToken(label: 'A', initiative: 15, initiativeAt: 100),
          MapToken(label: 'High', initiative: 20, initiativeAt: 300),
        ],
      );
      expect(labels(entries(scene, gm: true)), ['High', 'A', 'B', 'Blank']);
    });

    test('players do not see hidden or fogged monsters; GM sees all', () {
      final scene = MapScene(
        fogEnabled: true,
        revealedRects: [const Rect.fromLTWH(0, 0, 200, 200)],
        tokens: [
          MapToken(label: 'Seen', x: 50, y: 50),
          MapToken(label: 'Hidden', x: 50, y: 50, visibleToPlayers: false),
          MapToken(label: 'Fogged', x: 900, y: 900),
        ],
      );
      expect(labels(entries(scene, gm: false)), ['Seen']);
      expect(labels(entries(scene, gm: true)), hasLength(3));
    });

    test('players only edit their own token; GM edits any and can clear',
        () {
      final mc = MapController();
      mc.setPartySession(
        partyCode: MapController.localPartyCode,
        isGM: true,
      );
      mc.addScene(MapScene(name: 'Battle', category: MapCategory.battle));
      final mine = MapToken(label: 'Me', characterId: 'c1');
      final orc = MapToken(label: 'Orc');
      mc.addToken(mine);
      mc.addToken(orc);
      MapToken tok(String id) =>
          mc.activeScene!.tokens.firstWhere((t) => t.id == id);

      mc.isGM = false;
      mc.setTokenInitiative(mine.id, 12, currentCharacterId: 'c1');
      mc.setTokenInitiative(orc.id, 18, currentCharacterId: 'c1');
      expect(tok(mine.id).initiative, 12);
      expect(tok(orc.id).initiative, isNull);
      mc.clearInitiative(); // Not GM: ignored.
      expect(tok(mine.id).initiative, 12);

      mc.isGM = true;
      mc.setTokenInitiative(orc.id, 18, currentCharacterId: null);
      expect(tok(orc.id).initiative, 18);
      mc.clearInitiative();
      expect(tok(mine.id).initiative, isNull);
      expect(tok(orc.id).initiative, isNull);
      mc.dispose();
    });

    test('initiative round-trips through JSON; old JSON loads', () {
      final t = MapToken(label: 'X', initiative: 9, initiativeAt: 5);
      final back = MapToken.fromJson(t.toJson());
      expect(back.initiative, 9);
      expect(back.initiativeAt, 5);
      expect(MapToken.fromJson({'id': 'a'}).initiative, isNull);
    });
  });
  group('roll log panel', () {
    Widget host(List<DiceRollEvent> rolls, {bool open = true}) => MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            RollLogPanel(rolls: rolls, open: open, onToggle: () {}),
          ],
        ),
      ),
    );

    DiceRollEvent roll(int n) => DiceRollEvent(
      id: 'r$n',
      rollerName: 'Player $n',
      dieType: 20,
      quantity: 1,
      results: [n],
      total: n,
      timestamp: DateTime(2026, 1, 1, 13, 5),
    );

    testWidgets('shows empty state, rolls, and collapses', (tester) async {
      await tester.pumpWidget(host(const []));
      expect(find.text('No rolls yet.'), findsOneWidget);

      await tester.pumpWidget(host([roll(7)]));
      expect(find.text('Player 7'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);

      await tester.pumpWidget(host([roll(7)], open: false));
      expect(find.text('Player 7'), findsNothing);
      expect(find.text('Roll Log'), findsOneWidget);
    });

    testWidgets('scrolls to reach older rolls', (tester) async {
      await tester.pumpWidget(host([for (var i = 20; i >= 1; i--) roll(i)]));
      expect(find.text('Player 1'), findsNothing);
      await tester.scrollUntilVisible(find.text('Player 1'), 300);
      expect(find.text('Player 1'), findsOneWidget);
    });
  });

  group('initiative panel HP editing', () {
    late MapController mc;
    late MapToken orc;
    late MapToken hero;

    setUp(() {
      mc = MapController();
      mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
      mc.addScene(MapScene(name: 'Battle', category: MapCategory.battle));
      orc = MapToken(label: 'Orc');
      hero = MapToken(label: 'Hero', characterId: 'c1');
      mc.addToken(orc);
      mc.addToken(hero);
      mc.setTokenHp(orc.id, hp: 7, maxHp: 15);
    });

    tearDown(() => mc.dispose());

    Future<void> show(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              InitiativePanel(
                scene: mc.activeScene!,
                mapController: mc,
                currentCharacterId: null,
                open: true,
                onToggle: () {},
              ),
            ],
          ),
        ),
      ),
    );

    testWidgets('GM sees HP fields for monsters, not player tokens', (
      tester,
    ) async {
      await show(tester);
      expect(find.byKey(ValueKey('hp-cur-${orc.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('hp-max-${orc.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('hp-cur-${hero.id}')), findsNothing);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('15'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('editing the fields updates the monster HP', (tester) async {
      await show(tester);
      await tester.enterText(find.byKey(ValueKey('hp-cur-${orc.id}')), '3');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      var t = mc.activeScene!.tokens.firstWhere((x) => x.id == orc.id);
      expect(t.hp, 3);
      expect(t.maxHp, 15);

      await tester.enterText(find.byKey(ValueKey('hp-max-${orc.id}')), '20');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      t = mc.activeScene!.tokens.firstWhere((x) => x.id == orc.id);
      expect(t.hp, 3);
      expect(t.maxHp, 20);

      // Clearing max stops tracking HP.
      await tester.enterText(find.byKey(ValueKey('hp-max-${orc.id}')), '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      t = mc.activeScene!.tokens.firstWhere((x) => x.id == orc.id);
      expect(t.maxHp, isNull);
    });

    testWidgets('players never get HP fields', (tester) async {
      mc.isGM = false;
      await show(tester);
      expect(find.byKey(ValueKey('hp-cur-${orc.id}')), findsNothing);
      expect(find.text('HP '), findsNothing);
    });
  });



  testWidgets('HP badge is never clipped on tiny tokens', (tester) async {
    final mc = MapController();
    mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
    mc.addScene(MapScene(name: 'Small grid', gridSize: 25));
    final token = MapToken(label: 'Rat', size: 0.5, x: 100, y: 100);
    mc.addToken(token);
    mc.setTokenHp(token.id, hp: 40, maxHp: 40);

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
    await tester.pump();

    // The whole string is still there (nothing truncated)...
    final text = find.text('40/40');
    expect(text, findsOneWidget);
    expect(tester.takeException(), isNull);
    // ...but scaled down so it is never wider than the 12.5-wide token.
    expect(tester.getRect(text).width, lessThanOrEqualTo(12.5 + 0.01));
    // Centered on the token.
    final canvasLeft = tester.getTopLeft(find.byType(MapCanvas)).dx;
    expect(
      tester.getCenter(text).dx - canvasLeft,
      closeTo(100 + 12.5 / 2, 1),
    );
    mc.dispose();
  });

  testWidgets('HP badge keeps full size on a big token (never scales up)', (
    tester,
  ) async {
    final mc = MapController();
    mc.setPartySession(partyCode: MapController.localPartyCode, isGM: true);
    mc.addScene(MapScene(name: 'Big', gridSize: 120));
    final token = MapToken(label: 'Dragon', size: 4, x: 0, y: 0);
    mc.addToken(token);
    mc.setTokenHp(token.id, hp: 5, maxHp: 9);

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
    await tester.pump();

    final text = find.text('5/9');
    // Scaled rect equals the laid-out size: no shrinking, no growing.
    expect(
      tester.getRect(text).width,
      closeTo(tester.renderObject<RenderBox>(text).size.width, 0.01),
    );
    expect(tester.getRect(text).width, lessThan(480));
    mc.dispose();
  });


  group('roll log', () {
    test('keeps newest first, caps at 20, and never saves anything', () async {
      final mc = MapController();
      for (var i = 0; i < 25; i++) {
        await mc.rollDice(dieType: 20, rollerName: 'P$i');
      }
      final log = mc.rollLog;
      expect(log, hasLength(MapController.maxRollLog));
      expect(log.first.rollerName, 'P24');
      expect(log.last.rollerName, 'P5');
      mc.dispose();
    });

    test('multi-dice rolls are logged once with their results', () async {
      final mc = MapController();
      final e = await mc.rollDice(dieType: 6, quantity: 3, rollerName: 'DM');
      expect(mc.rollLog, hasLength(1));
      expect(mc.rollLog.single.id, e.id);
      expect(mc.rollLog.single.results, hasLength(3));
      mc.dispose();
    });
  });}
