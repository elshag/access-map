import 'package:flutter/material.dart';

import '../data/models.dart';
import '../ontology/rating_engine.dart';
import 'band_style.dart';

/// Details of one place: overall rating and, per feature, which ontology
/// rules the verified consensus meets.
class NodeSheet extends StatelessWidget {
  const NodeSheet({super.key, required this.node, required this.engine, required this.onReport});

  final MapNode node;
  final RatingEngine engine;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      maxChildSize: 0.9,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(node.name, style: text.titleLarge),
          Text(
            '${facilityCategories[node.category] ?? node.category} · '
            '${node.reporterCount} ${node.reporterCount == 1 ? 'reporter' : 'reporters'}',
            style: text.bodyMedium,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: RatingBadge(rating: node.rating, band: node.ratingBand, pending: node.isPending),
          ),
          if (node.isPending)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Only you can see this place until 3 people report it and their reports agree.'),
            ),
          if (!node.isPending && node.consensus.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('No verified reports yet. Be the first to check this place.'),
            ),
          for (final entry in node.consensus.entries) _feature(context, entry.key, entry.value),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onReport,
            icon: const Icon(Icons.add_location_alt),
            label: const Text('Report accessibility here'),
          ),
        ],
      ),
    );
  }

  Widget _feature(BuildContext context, String key, Map<String, Object> params) {
    final e = engine.evaluate(key, params);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(e.featureType.label, style: Theme.of(context).textTheme.titleSmall)),
                RatingBadge(rating: e.score, band: engine.ontology.bandFor(e.score)?.id),
              ],
            ),
            const SizedBox(height: 6),
            for (final c in e.checks)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Icon(c.passed ? Icons.check_circle : Icons.cancel,
                        size: 18, color: c.passed ? const Color(0xFF1B7F3B) : const Color(0xFFC62828)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(c.parameter.label)),
                    Text(_value(c)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _value(RuleCheck c) {
    final v = c.value;
    if (v is bool) return v ? 'Yes' : 'No';
    final n = (v as num).toDouble();
    final s = n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
    return '$s ${c.parameter.unit ?? ''}'.trim();
  }
}
