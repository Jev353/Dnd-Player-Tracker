import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;

import '../../models/map_scene.dart';
import '../../models/map_token.dart';
import '../../state/map_controller.dart';
import 'map_canvas.dart' show isTokenFogged, parseHexColor;

/// Tokens to list in the initiative panel, in display order.
///
/// The GM sees every token. Players see only tokens that are visible to
/// players and not under fog. Order: highest initiative first; ties go to
/// whoever entered their number first; tokens without a number come last,
/// in map order.
List<MapToken> initiativeEntries(
  MapScene scene, {
  required bool isGM,
  required String? currentCharacterId,
  required String? gmTargetCharacterId,
}) {
  final shown = [
    for (final t in scene.tokens)
      if (isGM ||
          (t.visibleToPlayers &&
              !isTokenFogged(
                scene,
                t,
                currentCharacterId: currentCharacterId,
                gmTargetCharacterId: gmTargetCharacterId,
                isGM: isGM,
              )))
        t,
  ];
  final order = {for (var i = 0; i < shown.length; i++) shown[i].id: i};
  shown.sort((a, b) {
    final ai = a.initiative;
    final bi = b.initiative;
    if (ai == null && bi == null) return order[a.id]!.compareTo(order[b.id]!);
    if (ai == null) return 1;
    if (bi == null) return -1;
    if (ai != bi) return bi.compareTo(ai);
    final at = a.initiativeAt ?? 0;
    final bt = b.initiativeAt ?? 0;
    if (at != bt) return at.compareTo(bt);
    return order[a.id]!.compareTo(order[b.id]!);
  });
  return shown;
}

/// Right-hand initiative list for battle maps. Just a sorted list of rolls:
/// it does not track whose turn it is. Collapsible.
class InitiativePanel extends StatelessWidget {
  const InitiativePanel({
    super.key,
    required this.scene,
    required this.mapController,
    required this.currentCharacterId,
    required this.open,
    required this.onToggle,
  });

  final MapScene scene;
  final MapController mapController;
  final String? currentCharacterId;
  final bool open;
  final VoidCallback onToggle;

  static const double width = 230;

  Widget _collapsed(ColorScheme scheme) => Material(
    color: scheme.surfaceContainer,
    child: SizedBox(
      width: 40,
      child: Column(
        children: [
          IconButton(
            tooltip: 'Show initiative',
            onPressed: onToggle,
            icon: const Icon(Icons.chevron_left),
          ),
          const SizedBox(height: 8),
          RotatedBox(
            quarterTurns: 1,
            child: Text('Initiative', style: TextStyle(color: scheme.primary)),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!open) return _collapsed(scheme);
    final isGM = mapController.isGM;
    final entries = initiativeEntries(
      scene,
      isGM: isGM,
      currentCharacterId: currentCharacterId,
      gmTargetCharacterId: mapController.fogTargetCharacterId,
    );
    return Material(
      color: scheme.surfaceContainer,
      child: SizedBox(
        width: width,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Initiative',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (isGM)
                    IconButton(
                      tooltip: 'Clear all initiative numbers',
                      onPressed: entries.any((t) => t.initiative != null)
                          ? mapController.clearInitiative
                          : null,
                      icon: const Icon(Icons.layers_clear),
                    ),
                  IconButton(
                    tooltip: 'Hide initiative',
                    onPressed: onToggle,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('No tokens on this map.'))
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, i) {
                        final t = entries[i];
                        final editable =
                            isGM ||
                            (t.characterId != null &&
                                t.characterId == currentCharacterId);
                        return InitiativeRow(
                          key: ValueKey(t.id),
                          token: t,
                          editable: editable,
                          onChanged: (v) => mapController.setTokenInitiative(
                            t.id,
                            v,
                            currentCharacterId: currentCharacterId,
                          ),
                          // Monster HP is editable by the GM only. Player
                          // tokens read their HP from the character sheet.
                          onHpChanged: isGM && t.characterId == null
                              ? (hp, maxHp) => mapController.setTokenHp(
                                  t.id,
                                  hp: hp,
                                  maxHp: maxHp,
                                )
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row: color dot, name, and the roll (editable when permitted). When
/// [onHpChanged] is set (GM, monsters) it also shows editable `current / max`
/// HP fields under the name.
class InitiativeRow extends StatefulWidget {
  const InitiativeRow({
    super.key,
    required this.token,
    required this.editable,
    required this.onChanged,
    this.onHpChanged,
  });

  final MapToken token;
  final bool editable;
  final void Function(int? value) onChanged;

  /// Called with the new (current, max). A null max means "stop tracking HP".
  final void Function(int? hp, int? maxHp)? onHpChanged;

  @override
  State<InitiativeRow> createState() => _InitiativeRowState();
}

class _InitiativeRowState extends State<InitiativeRow> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.token.initiative?.toString() ?? '',
  );
  final FocusNode _focus = FocusNode();
  late final TextEditingController _hpCtl = TextEditingController(
    text: widget.token.hp?.toString() ?? '',
  );
  late final TextEditingController _maxCtl = TextEditingController(
    text: widget.token.maxHp?.toString() ?? '',
  );
  final FocusNode _hpFocus = FocusNode();
  final FocusNode _maxFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
    void hpListener() {
      // Commit once focus has left both HP fields.
      if (!_hpFocus.hasFocus && !_maxFocus.hasFocus) _commitHp();
    }

    _hpFocus.addListener(hpListener);
    _maxFocus.addListener(hpListener);
  }

  @override
  void didUpdateWidget(InitiativeRow old) {
    super.didUpdateWidget(old);
    // Take remote changes unless the user is mid-edit.
    final text = widget.token.initiative?.toString() ?? '';
    if (!_focus.hasFocus && _controller.text != text) {
      _controller.text = text;
    }
    final hp = widget.token.hp?.toString() ?? '';
    if (!_hpFocus.hasFocus && _hpCtl.text != hp) _hpCtl.text = hp;
    final max = widget.token.maxHp?.toString() ?? '';
    if (!_maxFocus.hasFocus && _maxCtl.text != max) _maxCtl.text = max;
  }

  @override
  void dispose() {
    _focus.dispose();
    _hpFocus.dispose();
    _maxFocus.dispose();
    _controller.dispose();
    _hpCtl.dispose();
    _maxCtl.dispose();
    super.dispose();
  }

  /// Saves the HP fields. Empty/zero max clears HP; an empty current becomes
  /// the existing current (or full HP when the token had none).
  void _commitHp() {
    final cb = widget.onHpChanged;
    if (cb == null) return;
    final t = widget.token;
    final max = int.tryParse(_maxCtl.text.trim());
    if (max == null || max <= 0) {
      if (t.maxHp != null) cb(null, null);
      return;
    }
    final cur = int.tryParse(_hpCtl.text.trim()) ?? t.hp ?? max;
    if (cur != t.hp || max != t.maxHp) cb(cur, max);
  }

  Widget _hpField(
    TextEditingController c,
    FocusNode f,
    String key,
    String hint,
  ) => SizedBox(
    width: 46,
    child: TextField(
      key: ValueKey(key),
      controller: c,
      focusNode: f,
      textAlign: TextAlign.center,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
      ),
      onSubmitted: (_) => _commitHp(),
    ),
  );

  Widget? _hpEditor() {
    if (widget.onHpChanged == null) return null;
    final id = widget.token.id;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          const Text('HP ', style: TextStyle(fontSize: 12)),
          _hpField(_hpCtl, _hpFocus, 'hp-cur-$id', 'cur'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('/'),
          ),
          _hpField(_maxCtl, _maxFocus, 'hp-max-$id', 'max'),
        ],
      ),
    );
  }

  void _commit() {
    if (!widget.editable) return;
    final v = int.tryParse(_controller.text.trim());
    if (v != widget.token.initiative) widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.token;
    final color = parseHexColor(t.colorHex);
    final hpEditor = _hpEditor();
    // A custom row (not a ListTile): a ListTile subtitle only gets ~78px in
    // this narrow panel, which is too small for the two HP fields.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.35),
                  border: Border.all(color: color, width: 2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        t.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: t.visibleToPlayers
                              ? null
                              : Theme.of(context).hintColor,
                        ),
                      ),
                    ),
                    if (!t.visibleToPlayers) ...[
                      const SizedBox(width: 4),
                      const Icon(Icons.visibility_off, size: 14),
                    ],
                  ],
                ),
              ),
              SizedBox(
                width: 56,
                child: widget.editable
                    ? TextField(
                        controller: _controller,
                        focusNode: _focus,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '-',
                        ),
                        onSubmitted: (_) => _commit(),
                      )
                    : Text(
                        t.initiative?.toString() ?? '-',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ],
          ),
          // Indented to line up under the name.
          if (hpEditor != null)
            Padding(padding: const EdgeInsets.only(left: 28), child: hpEditor),
        ],
      ),
    );
  }
}
