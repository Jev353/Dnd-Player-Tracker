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

/// One row: color dot, name, and the roll (editable when permitted).
class InitiativeRow extends StatefulWidget {
  const InitiativeRow({
    super.key,
    required this.token,
    required this.editable,
    required this.onChanged,
  });

  final MapToken token;
  final bool editable;
  final void Function(int? value) onChanged;

  @override
  State<InitiativeRow> createState() => _InitiativeRowState();
}

class _InitiativeRowState extends State<InitiativeRow> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.token.initiative?.toString() ?? '',
  );
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(InitiativeRow old) {
    super.didUpdateWidget(old);
    // Take remote changes unless the user is mid-edit.
    final text = widget.token.initiative?.toString() ?? '';
    if (!_focus.hasFocus && _controller.text != text) {
      _controller.text = text;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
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
    return ListTile(
      dense: true,
      leading: Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: 0.35),
          border: Border.all(color: color, width: 2),
        ),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              t.label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: t.visibleToPlayers ? null : Theme.of(context).hintColor,
              ),
            ),
          ),
          if (!t.visibleToPlayers) ...[
            const SizedBox(width: 4),
            const Icon(Icons.visibility_off, size: 14),
          ],
        ],
      ),
      trailing: SizedBox(
        width: 56,
        child: widget.editable
            ? TextField(
                controller: _controller,
                focusNode: _focus,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(isDense: true, hintText: '-'),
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
    );
  }
}
