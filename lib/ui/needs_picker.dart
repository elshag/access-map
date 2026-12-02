import 'package:flutter/material.dart';

import '../data/needs.dart';
import 'app_state.dart';
import 'theme.dart';

IconData needIcon(Need n) => switch (n) {
      Need.wheelchair => Icons.accessible_rounded,
      Need.walkingAid => Icons.assist_walker_rounded,
      Need.stroller => Icons.stroller_rounded,
      Need.lowVision => Icons.visibility_rounded,
    };

/// Two-column grid of big need cards (onboarding, Me tab, sheet).
class NeedsGrid extends StatelessWidget {
  const NeedsGrid({super.key, required this.selected, required this.onChanged});

  final Set<Need> selected;
  final ValueChanged<Set<Need>> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 300 && MediaQuery.textScalerOf(context).scale(1) < 1.6 ? 2 : 1;
      final w = (box.maxWidth - 12 * (cols - 1)) / cols;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final n in Need.values)
            SizedBox(
              width: w,
              child: Semantics(
                selected: selected.contains(n),
                button: true,
                child: Material(
                  color: selected.contains(n) ? c.primarySoft : c.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                    side: BorderSide(color: selected.contains(n) ? c.primary : c.line, width: 2),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => onChanged(
                        selected.contains(n) ? ({...selected}..remove(n)) : {...selected, n}),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 100),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(needIcon(n), color: c.primary, size: 32),
                                const Spacer(),
                                if (selected.contains(n)) Icon(Icons.check_circle_rounded, color: c.primary),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(n.label, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: context.colors.ink)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }
}

/// Bottom sheet to change needs from the map.
Future<void> showNeedsSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) {
        final app = AppScope.of(c);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('What should we check for you?', style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('Places are rated on the features that matter for your choice.',
                  style: Theme.of(c).textTheme.bodyMedium),
              const SizedBox(height: 16),
              NeedsGrid(selected: app.needs, onChanged: (v) => app.needs = v),
              const SizedBox(height: 20),
              FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
            ],
          ),
        );
      },
    );
