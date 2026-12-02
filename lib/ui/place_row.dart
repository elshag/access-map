import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/needs.dart';
import 'app_state.dart';
import 'node_sheet.dart';
import 'place_actions.dart';
import 'status.dart';
import 'theme.dart';

/// One place in a list: pin, name, a reason line and the score.
class PlaceRow extends StatelessWidget {
  const PlaceRow({
    super.key,
    required this.node,
    required this.onTap,
    this.distanceMeters,
    this.dense = false,
  });

  final MapNode node;
  final VoidCallback onTap;
  final double? distanceMeters;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = statusFor(node, app.needs, app.engine.ontology);
    final style = StatusStyle.of(context, s.status);
    final parts = [
      facilityCategories[node.category] ?? node.category,
      if (distanceMeters != null) distanceText(distanceMeters!),
      reasonLine(node, app),
    ];
    final row = Row(
      children: [
        StatusPin(status: s.status, icon: categoryIcon(node.category), size: dense ? 44 : 48),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // never cut the name: people with large text must read it
              Text(node.name,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: context.colors.ink)),
              const SizedBox(height: 2),
              Text(parts.join(' · '), style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
        if (s.score != null) ...[
          const SizedBox(width: 8),
          ScoreBadge(status: s.status, score: s.score),
        ],
      ],
    );
    return Semantics(
      button: true,
      label: '${node.name}, ${style.label}${s.score != null ? ', ${s.score} of 100' : ''}, ${parts.join(', ')}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.card),
        onTap: onTap,
        child: Padding(padding: EdgeInsets.symmetric(vertical: dense ? 6 : 14, horizontal: dense ? 0 : 14), child: row),
      ),
    );
  }
}

/// Why a place has its status, in a few words: the first failed rule, or
/// how it was verified.
String reasonLine(MapNode n, AppState app) {
  if (n.isPending) return '${n.reporterCount} of 3 checks';
  if (n.consensus.isEmpty) return 'Not checked yet';
  final wanted = {for (final need in app.needs) ...need.features};
  for (final e in n.consensus.entries) {
    if (wanted.isNotEmpty && !wanted.contains(e.key)) continue; // not this person's barrier
    final ev = app.engine.evaluate(e.key, e.value);
    for (final c in ev.checks) {
      if (!c.passed) return '${c.parameter.label}: ${formatValue(c.value, c.parameter.unit)}';
    }
  }
  return n.reporterCount > 0 ? 'Verified by ${n.reporterCount}' : 'All checks pass';
}
