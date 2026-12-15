import 'package:flutter/material.dart';

import '../../models/map_layer.dart';
import '../../models/map_scene.dart';
import '../../models/map_token.dart';
import '../../state/character_controller.dart';
import '../../state/map_controller.dart';
import '../widgets/dice_roll_toast_overlay.dart';
import '../widgets/initiative_panel.dart';
import '../widgets/roll_log_panel.dart';
import '../widgets/map_canvas.dart';
import 'dice_roller_dialog.dart';
import 'map_dialogs.dart';
import 'map_token_dialog.dart';

/// True when [name] is the secret DM character name (case-insensitive).
bool isDmCharacterName(String? name) => name?.trim().toUpperCase() == 'DM';

/// Opens the Party Map as a ~90% viewport dialog.
Future<void> showMapModal(
  BuildContext context, {
  required MapController mapController,
  required CharacterController characterController,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => MapModal(
      mapController: mapController,
      characterController: characterController,
    ),
  );
}

class MapModal extends StatefulWidget {
  const MapModal({
    super.key,
    required this.mapController,
    required this.characterController,
  });

  final MapController mapController;
  final CharacterController characterController;

  @override
  State<MapModal> createState() => _MapModalState();
}

class _MapModalState extends State<MapModal> {
  late MapCategory _tab;
  String? _selectedSceneId;

  /// GM "Reveal Area" brush is active.
  bool _revealMode = false;

  /// GM "Cover Area" brush (puts fog back) is active.
  bool _coverMode = false;

  /// Ruler tool is active (only takes effect on gridded maps).
  bool _measureMode = false;

  /// Initiative list (battle maps) is expanded.
  bool _initiativeOpen = true;

  /// Roll log (left side) is expanded.
  bool _rollLogOpen = true;

  MapController get _map => widget.mapController;
  CharacterController get _chars => widget.characterController;

  @override
  void initState() {
    super.initState();
    _tab = _map.activeScene?.category ?? MapCategory.world;
    _selectedSceneId = _map.activeScene?.id;
    // Defer: notifying listeners during initState would assert. Always
    // re-sync the session to the current room (it may have changed).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final code = _currentCode;
      if (_map.partyCode != code) {
        _map.setPartySession(partyCode: code, isGM: _map.isGM);
      }
    });
  }

  String get _currentCode =>
      _chars.currentRoomCode ?? MapController.localPartyCode;

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _toggleRole() async {
    if (_map.isGM) {
      await _map.releaseGm();
      return;
    }
    final ok = await _map.requestGm();
    if (!ok && mounted) {
      _toast(
        _map.syncError ?? 'Another player is already the GM for this party.',
      );
    }
  }

  Future<void> _forceTakeover() async {
    final ok = await _map.forceRequestGm();
    if (!mounted) return;
    _toast(ok ? 'You are now the GM.' : (_map.syncError ?? 'Takeover failed.'));
  }

  void _dropMyCharacter() {
    final scene = _map.activeScene;
    final c = _chars.active;
    if (scene == null) {
      _toast('No active scene yet.');
      return;
    }
    if (c == null) return;
    if (scene.tokens.any((t) => t.characterId == c.id)) {
      _toast('${c.name} is already on this map.');
      return;
    }
    _map.addToken(
      MapToken(
        characterId: c.id,
        label: c.name,
        x: scene.gridSize,
        y: scene.gridSize,
      ),
      currentCharacterId: c.id,
    );
  }

  Future<void> _addScene() async {
    final scene = await showDialog<MapScene>(
      context: context,
      builder: (_) => AddSceneDialog(initialCategory: _tab),
    );
    if (scene == null) return;
    // In a synced party, local files are uploaded so players can load them.
    final url = await _map.resolveImageUrl(scene.imageUrl);
    if (!mounted) return;
    final isLocalFile =
        url.trim().isNotEmpty &&
        !url.startsWith('http://') &&
        !url.startsWith('https://');
    if (_map.isSynced && isLocalFile) {
      _toast('Image upload failed; players will not see this map image.');
    }
    _map.addScene(scene.copyWith(imageUrl: url));
    setState(() {
      _tab = scene.category;
      _selectedSceneId = scene.id;
    });
  }

  Future<void> _addLayer() async {
    final layer = await showDialog<MapLayer>(
      context: context,
      builder: (_) => const AddLayerDialog(),
    );
    if (layer == null) return;
    // In a synced party, local files are uploaded so players can load them.
    final url = await _map.resolveImageUrl(layer.imageUrl);
    if (!mounted) return;
    final isLocalFile =
        url.trim().isNotEmpty &&
        !url.startsWith('http://') &&
        !url.startsWith('https://');
    if (_map.isSynced && isLocalFile) {
      _toast('Image upload failed; players will not see this layer image.');
    }
    _map.addLayer(layer.copyWith(imageUrl: url));
  }

  Future<void> _addNpc() async {
    final token = await showDialog<MapToken>(
      context: context,
      builder: (_) => const AddTokenDialog(),
    );
    if (token == null) return;
    final g = _map.activeScene?.gridSize ?? 50;
    _map.addToken(token.copyWith(x: g * 2, y: g * 2));
  }

  /// Live HP for a player's token: your own sheet, else the synced party copy.
  ({int current, int max})? _playerHp(String characterId) {
    final mine = _chars.active;
    if (mine != null && mine.id == characterId) {
      return (current: mine.hpCurrent, max: mine.hpMax);
    }
    for (final m in _chars.partyMembers) {
      if (m.id == characterId) return (current: m.hpCurrent, max: m.hpMax);
    }
    return null;
  }

  Future<void> _tokenMenu(MapToken token, Offset pos) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        PopupMenuItem(
          value: 'toggle',
          child: Text(
            token.visibleToPlayers ? 'Hide from players' : 'Show to players',
          ),
        ),
        const PopupMenuItem(value: 'hp', child: Text('Set HP...')),
        const PopupMenuItem(value: 'delete', child: Text('Delete token')),
      ],
    );
    if (choice == 'hp') {
      if (!mounted) return;
      final result = await showDialog<TokenHp>(
        context: context,
        builder: (_) => SetHpDialog(token: token),
      );
      if (result != null) {
        _map.setTokenHp(token.id, hp: result.hp, maxHp: result.maxHp);
      }
    }
    if (choice == 'toggle') _map.toggleTokenVisibility(token.id);
    if (choice == 'delete') _map.removeToken(token.id);
  }

  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Party Map',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
            SegmentedButton<MapCategory>(
              showSelectedIcon: false,
              segments: [
                for (final c in MapCategory.values)
                  ButtonSegment(value: c, label: Text(categoryLabel(c))),
              ],
              // Connected players are locked to the GM's scene, so the tabs
              // just mirror its category and cannot be changed.
              selected: {
                _map.isSynced && !_map.isGM
                    ? (_map.activeScene?.category ?? _tab)
                    : _tab,
              },
              onSelectionChanged: _map.isSynced && !_map.isGM
                  ? null
                  : (s) => setState(() {
                      _tab = s.first;
                      final inTab = _map.scenes.where(
                        (x) => x.category == _tab,
                      );
                      if (!inTab.any((x) => x.id == _selectedSceneId)) {
                        _selectedSceneId = inTab.isEmpty
                            ? null
                            : inTab.first.id;
                        final id = _selectedSceneId;
                        if (id != null) _map.viewScene(id);
                      }
                    }),
            ),
            Chip(
              avatar: const Icon(Icons.vpn_key, size: 16),
              label: Text('Party: ${_map.partyCode ?? '-'}'),
            ),
            if (_map.syncError != null)
              Tooltip(
                message: _map.syncError!,
                child: Chip(
                  avatar: Icon(
                    Icons.sync_problem,
                    size: 16,
                    color: scheme.error,
                  ),
                  label: const Text('Sync issue'),
                ),
              ),
            Chip(
              avatar: Icon(_map.isGM ? Icons.shield : Icons.person, size: 16),
              label: Text(_map.isGM ? 'GM Mode' : 'Player Mode'),
            ),
            Tooltip(
              message: _map.gmTaken
                  ? 'Another player is already the GM for this party.'
                  : '',
              child: OutlinedButton.icon(
                onPressed: _map.gmTaken ? null : _toggleRole,
                icon: Icon(_map.isGM ? Icons.logout : Icons.shield_outlined),
                label: Text(
                  _map.isGM
                      ? 'Release GM'
                      : (_map.gmTaken ? 'GM taken' : 'Become GM'),
                ),
              ),
            ),
            if (_map.gmTaken &&
                !_map.isGM &&
                isDmCharacterName(_chars.active?.name))
              FilledButton.icon(
                key: const ValueKey('force-takeover-dm'),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: _forceTakeover,
                icon: const Icon(Icons.warning_amber),
                label: const Text('Force Takeover DM'),
              ),
            Tooltip(
              message: _map.activeScene?.gridEnabled == true
                  ? 'Drag on the map to measure. Long-press or right-click to ping.'
                  : 'The ruler needs a map with a grid. Long-press or right-click to ping.',
              child: FilterChip(
                avatar: const Icon(Icons.straighten, size: 16),
                label: const Text('Ruler'),
                selected: _measureMode,
                onSelected: _map.activeScene?.gridEnabled == true
                    ? (v) => setState(() {
                        _measureMode = v;
                        if (v) {
                          _revealMode = false;
                          _coverMode = false;
                        }
                      })
                    : null,
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => showDiceRollerDialog(
                context,
                mapController: _map,
                rollerName: _chars.active?.name ?? '',
              ),
              icon: const Icon(Icons.casino_outlined),
              label: const Text('Roll Dice'),
            ),
            FilledButton.icon(
              onPressed: _dropMyCharacter,
              icon: const Icon(Icons.place),
              label: const Text('Drop My Character Token'),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gmToolbar(BuildContext context) {
    final scene = _map.activeScene;
    final inTab = _map.scenes.where((s) => s.category == _tab).toList();
    final selected = inTab.any((s) => s.id == _selectedSceneId)
        ? _selectedSceneId
        : null;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _addScene,
              icon: const Icon(Icons.add_photo_alternate),
              label: const Text('Add Map Scene'),
            ),
            DropdownButton<String>(
              hint: Text('${categoryLabel(_tab)} scenes'),
              value: selected,
              items: [
                for (final s in inTab)
                  DropdownMenuItem(
                    value: s.id,
                    child: Text(
                      s.id == _map.activeSceneId ? '${s.name} (live)' : s.name,
                    ),
                  ),
              ],
              // Switching only changes the GM's own view; players keep seeing
              // the pushed scene until "Push Scene to Party" is pressed.
              onChanged: (id) {
                if (id == null) return;
                setState(() => _selectedSceneId = id);
                _map.viewScene(id);
              },
            ),
            FilledButton.icon(
              onPressed: selected == null || selected == _map.activeSceneId
                  ? null
                  : () {
                      _map.setActiveScene(selected);
                      _toast('Scene pushed to party.');
                    },
              icon: const Icon(Icons.send),
              label: const Text('Push Scene to Party'),
            ),
            if (scene != null) ..._layerControls(scene),
            if (scene != null) ..._sceneControls(scene),
          ],
        ),
      ),
    );
  }

  /// Layer picker for the viewed scene. Like scenes, switching only changes
  /// the GM's view; "Push Layer to Party" is what players follow.
  List<Widget> _layerControls(MapScene scene) {
    final shown = _map.shownLayerId(scene);
    final layers = <MapLayer>[
      MapLayer(id: MapScene.baseLayerId, name: 'Base map'),
      ...scene.layers,
    ];
    final removable = shown != MapScene.baseLayerId;
    return [
      DropdownButton<String>(
        value: shown,
        items: [
          for (final l in layers)
            DropdownMenuItem(
              value: l.id,
              child: Text(
                l.id == scene.activeLayerId ? '${l.name} (live)' : l.name,
              ),
            ),
        ],
        onChanged: (id) {
          if (id != null) _map.viewLayer(id);
        },
      ),
      FilledButton.icon(
        onPressed: shown == scene.activeLayerId
            ? null
            : () {
                _map.pushLayer(shown);
                _toast('Layer pushed to party.');
              },
        icon: const Icon(Icons.layers),
        label: const Text('Push Layer to Party'),
      ),
      IconButton(
        tooltip: 'Add layer to this map',
        onPressed: _addLayer,
        icon: const Icon(Icons.add_to_photos),
      ),
      if (removable)
        IconButton(
          tooltip: 'Remove this layer',
          onPressed: () => _map.removeLayer(shown),
          icon: const Icon(Icons.layers_clear),
        ),
    ];
  }

  Future<void> _resetFog({required bool all}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Fog'),
        content: Text(
          all
              ? 'Cover the whole map again for all players?'
              : _map.fogTargetCharacterId == null
              ? 'Cover the global reveals again?'
              : "Remove this player's private reveals?",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (all) {
      _map.resetFog();
    } else {
      _map.resetTargetFog();
    }
  }

  List<DropdownMenuItem<String?>> _revealTargetItems(MapScene scene) {
    final names = <String, String>{};
    for (final c in _chars.characters) {
      names[c.id] = c.name;
    }
    for (final t in scene.tokens) {
      final id = t.characterId;
      if (id != null) names.putIfAbsent(id, () => t.label);
    }
    final current = _map.fogTargetCharacterId;
    if (current != null) names.putIfAbsent(current, () => current);
    return [
      const DropdownMenuItem<String?>(
        value: null,
        child: Text('All Players (Global)'),
      ),
      for (final e in names.entries)
        DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
    ];
  }

  List<Widget> _fogControls(MapScene scene) => [
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Fog of War'),
        Switch(
          value: scene.fogEnabled,
          onChanged: (v) {
            _map.setFogEnabled(v);
            if (!v) {
              setState(() {
                _revealMode = false;
                _coverMode = false;
              });
            }
          },
        ),
      ],
    ),
    if (scene.fogEnabled) ...[
      FilterChip(
        avatar: const Icon(Icons.brush, size: 16),
        label: const Text('Reveal Area (drag)'),
        selected: _revealMode,
        onSelected: (v) => setState(() {
          _revealMode = v;
          if (v) {
            _measureMode = false;
            _coverMode = false;
          }
        }),
      ),
      FilterChip(
        avatar: const Icon(Icons.cloud, size: 16),
        label: const Text('Cover Area (drag)'),
        selected: _coverMode,
        onSelected: (v) => setState(() {
          _coverMode = v;
          if (v) {
            _measureMode = false;
            _revealMode = false;
          }
        }),
      ),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Reveal To: '),
          DropdownButton<String?>(
            value: _map.fogTargetCharacterId,
            items: _revealTargetItems(scene),
            onChanged: _map.setFogTargetCharacterId,
          ),
        ],
      ),
      SizedBox(
        width: 260,
        child: Row(
          children: [
            Text('Brush: ${_map.fogBrushRadius.round()}px'),
            Expanded(
              child: Slider(
                min: MapController.minFogBrushRadius,
                max: MapController.maxFogBrushRadius,
                value: _map.fogBrushRadius,
                onChanged: _map.setFogBrushRadius,
              ),
            ),
          ],
        ),
      ),
      OutlinedButton.icon(
        onPressed: () => _resetFog(all: false),
        icon: const Icon(Icons.cloud),
        label: Text(
          _map.fogTargetCharacterId == null
              ? 'Reset Global Fog'
              : 'Reset Player Fog',
        ),
      ),
      OutlinedButton.icon(
        onPressed: () => _resetFog(all: true),
        icon: const Icon(Icons.cloud_off),
        label: const Text('Reset All Fog'),
      ),
    ],
  ];

  List<Widget> _sceneControls(MapScene scene) => [
    ..._fogControls(scene),
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Grid'),
        Switch(
          value: scene.gridEnabled,
          onChanged: (v) => _map.updateSceneSettings(scene.id, gridEnabled: v),
        ),
      ],
    ),
    SizedBox(
      width: 220,
      child: Row(
        children: [
          Expanded(
            child: Slider(
              min: 25,
              max: 120,
              value: scene.gridSize.clamp(25, 120).toDouble(),
              onChanged: (v) => _map.updateSceneSettings(
                scene.id,
                gridSize: v.roundToDouble(),
              ),
            ),
          ),
          Text('${scene.gridSize.round()}px'),
        ],
      ),
    ),
    OutlinedButton.icon(
      onPressed: _addNpc,
      icon: const Icon(Icons.pets),
      label: const Text('Add Monster/NPC Token'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: size.width * 0.05,
        vertical: size.height * 0.05,
      ),
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: Listenable.merge([_map, _chars]),
        builder: (context, _) {
          final scene = _map.activeScene;
          final Widget canvas = scene == null
              ? Center(
                  child: Text(
                    _map.isGM
                        ? 'No scenes yet. Add a map scene to begin.'
                        : 'Waiting for the GM to push a scene...',
                  ),
                )
              : MapCanvas(
                  key: ValueKey(scene.id),
                  scene: scene,
                  mapController: _map,
                  currentCharacterId: _chars.active?.id,
                  onTokenMenu: _tokenMenu,
                  revealMode: _revealMode,
                  coverMode: _coverMode,
                  measureMode: _measureMode,
                  playerHp: _playerHp,
                  pingerName: _map.isGM ? 'DM' : (_chars.active?.name ?? ''),
                );
          return Stack(
            children: [
              Column(
                children: [
                  _header(context),
                  if (_map.isGM) _gmToolbar(context),
                  Expanded(
                    child: ClipRect(
                      child: Row(
                        children: [
                          RollLogPanel(
                            rolls: _map.rollLog,
                            open: _rollLogOpen,
                            onToggle: () => setState(
                              () => _rollLogOpen = !_rollLogOpen,
                            ),
                          ),
                          Expanded(child: ClipRect(child: canvas)),
                          if (scene != null &&
                              scene.category == MapCategory.battle)
                            InitiativePanel(
                              scene: scene,
                              mapController: _map,
                              currentCharacterId: _chars.active?.id,
                              open: _initiativeOpen,
                              onToggle: () => setState(
                                () => _initiativeOpen = !_initiativeOpen,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              Positioned.fill(
                child: DiceRollToastOverlay(
                  mapController: widget.mapController,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
