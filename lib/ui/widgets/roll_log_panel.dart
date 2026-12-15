import 'package:flutter/material.dart';

import '../../models/dice_roll_event.dart';

/// Left-hand log of the most recent dice rolls, newest first. Scrollable and
/// collapsible. Read-only; the data lives in [MapController.rollLog].
class RollLogPanel extends StatelessWidget {
  const RollLogPanel({
    super.key,
    required this.rolls,
    required this.open,
    required this.onToggle,
  });

  final List<DiceRollEvent> rolls;
  final bool open;
  final VoidCallback onToggle;

  static const double width = 240;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!open) {
      return Material(
        color: scheme.surfaceContainer,
        child: SizedBox(
          width: 40,
          child: Column(
            children: [
              IconButton(
                tooltip: 'Show roll log',
                onPressed: onToggle,
                icon: const Icon(Icons.chevron_right),
              ),
              const SizedBox(height: 8),
              RotatedBox(
                quarterTurns: 1,
                child: Text(
                  'Roll Log',
                  style: TextStyle(color: scheme.primary),
                ),
              ),
            ],
          ),
        ),
      );
    }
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
                      'Roll Log',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Hide roll log',
                    onPressed: onToggle,
                    icon: const Icon(Icons.chevron_left),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: rolls.isEmpty
                  ? const Center(child: Text('No rolls yet.'))
                  : ListView.separated(
                      itemCount: rolls.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => _RollTile(event: rolls[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RollTile extends StatelessWidget {
  const _RollTile({required this.event});

  final DiceRollEvent event;

  String _time() {
    final t = event.timestamp.toLocal();
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dice = event.quantity == 1
        ? 'd${event.dieType}'
        : '${event.quantity}d${event.dieType}';
    return ListTile(
      dense: true,
      title: Text(
        event.rollerName.isEmpty ? 'Player' : event.rollerName,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        event.quantity == 1
            ? '$dice  -  ${_time()}'
            : '$dice (${event.results.join(', ')})  -  ${_time()}',
      ),
      trailing: Text(
        '${event.total}',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.bold,
          color: scheme.primary,
        ),
      ),
    );
  }
}
