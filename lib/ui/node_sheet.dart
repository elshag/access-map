import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/needs.dart';
import '../ontology/rating_engine.dart';
import 'app_state.dart';
import 'place_actions.dart';
import 'status.dart';
import 'theme.dart';

/// The place card: score ring, a plain sentence for the person's needs,
/// actions, measured facts and verified photos.
class NodeSheet extends StatelessWidget {
  const NodeSheet({super.key, required this.node, required this.onReport});

  final MapNode node;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final s = statusFor(node, app.needs, app.engine.ontology);
    final style = StatusStyle.of(context, s.status);
    final who = s.forNeeds ? app.needsPhrase : null;
    final headline = switch (s.status) {
      PlaceStatus.unknown => node.isPending ? 'Waiting for more reports' : 'Not checked yet',
      _ => who == null ? style.label : '${style.label} for $who',
    };
    final checkedFeatures = node.consensus.keys.toSet();
    final unchecked = node.consensus.isEmpty;
    final wanted = app.needs.isEmpty
        ? {for (final t in app.engine.ontology.featureTypes) t.key}
        : {for (final n in app.needs) ...n.features};
    final missing = [
      for (final t in app.engine.ontology.featureTypes)
        if (wanted.contains(t.key) && !checkedFeatures.contains(t.key)) t,
    ];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.62,
      minChildSize: 0.3,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: Text(node.name, style: text.titleLarge)),
                    const SizedBox(height: 2),
                    Text(facilityCategories[node.category] ?? node.category, style: text.bodyMedium),
                  ],
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'Close',
                style: IconButton.styleFrom(backgroundColor: c.background, minimumSize: const Size(48, 48)),
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Builder(builder: (context) {
            final verdict = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(headline, style: text.titleMedium?.copyWith(color: style.text, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(_trustLine(node), style: text.bodyMedium),
              ],
            );
            // stacked with large text, so words don't wrap one per line
            if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [ScoreRing(status: s.status, score: s.score), const SizedBox(height: 12), verdict],
              );
            }
            return Row(
              children: [
                ScoreRing(status: s.status, score: s.score),
                const SizedBox(width: 16),
                Expanded(child: verdict),
              ],
            );
          }),
          const SizedBox(height: 18),
          Row(
            children: [
              // an unchecked place needs a report more than directions
              Expanded(
                child: _Action(
                  main: !unchecked,
                  icon: Icons.directions_rounded,
                  label: 'Directions',
                  onTap: () => openDirections(context, node),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Action(
                    main: unchecked, icon: Icons.add_location_alt_rounded, label: 'Report', onTap: onReport),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Action(
                  icon: Icons.ios_share_rounded,
                  label: 'Share',
                  onTap: () => sharePlace(context, node, s),
                ),
              ),
            ],
          ),
          if (node.photos.isNotEmpty) _PhotoStrip(load: () => app.repository.photoUrls(node)),
          for (final entry in node.consensus.entries)
            _FeatureFacts(evaluation: app.engine.evaluate(entry.key, entry.value)),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(unchecked ? 'What to check' : 'Still to check', style: text.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in missing)
                  ActionChip(
                    avatar: Icon(Icons.add_rounded, size: 18, color: c.primary),
                    label: Text(t.label),
                    tooltip: 'Report ${t.label.toLowerCase()}',
                    onPressed: onReport,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 56,
            leading: Icon(Icons.flag_outlined, color: c.muted),
            title: Text(
              node.consensus.isEmpty ? 'Be the first to check this place' : 'Something changed? Report it',
              style: text.bodyLarge,
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: c.muted),
            onTap: onReport,
          ),
        ],
      ),
    );
  }

  static String _trustLine(MapNode n) {
    if (n.isPending) {
      final left = 3 - n.reporterCount;
      return left > 0
          ? 'Only you can see it until ${left == 1 ? '1 more person checks' : '$left more people check'} it.'
          : 'Reports disagree. Waiting for more people.';
    }
    if (n.consensus.isEmpty) return 'Be the first to check it. It takes about a minute.';
    final people = n.reporterCount == 1 ? '1 person' : '${n.reporterCount} people';
    final when = n.verifiedAt == null ? '' : ' · checked ${agoText(n.verifiedAt!)}';
    return n.source == 'dataset' && n.reporterCount == 0
        ? 'From the reference dataset$when'
        : 'Verified by $people$when';
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap, this.main = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool main;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = main ? Theme.of(context).colorScheme.onPrimary : c.primary;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: main ? c.primary : c.background,
        borderRadius: BorderRadius.circular(Radii.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.card),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 76),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: fg, size: 26),
                const SizedBox(height: 4),
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 14, color: main ? fg : c.ink)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One verified feature: its score and each measured rule as a tile.
class _FeatureFacts extends StatelessWidget {
  const _FeatureFacts({required this.evaluation});

  final FeatureEvaluation evaluation;

  @override
  Widget build(BuildContext context) {
    final e = evaluation;
    final app = AppScope.of(context);
    final status = e.score == null ? PlaceStatus.unknown : statusOfBand(app.engine.ontology.bandFor(e.score)?.id);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(e.featureType.label, style: Theme.of(context).textTheme.titleMedium)),
              ScoreBadge(status: status, score: e.score),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) {
              final twoCols = box.maxWidth >= 320 && MediaQuery.textScalerOf(context).scale(1) < 1.4;
              final w = twoCols ? (box.maxWidth - 10) / 2 : box.maxWidth;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [for (final c in e.checks) SizedBox(width: w, child: _Fact(check: c))],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.check});

  final RuleCheck check;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = check.passed ? c.ok : c.no;
    final value = formatValue(check.value, check.parameter.unit);
    return Semantics(
      label: '${check.parameter.label}: $value, ${check.passed ? 'meets the rule' : 'does not meet the rule'}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: c.background, borderRadius: BorderRadius.circular(18)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(check.parameter.label, style: Theme.of(context).textTheme.bodySmall, maxLines: 2),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(check.passed ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 20, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(value,
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: color)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String formatValue(Object v, String? unit) {
  if (v is bool) return v ? 'Yes' : 'No';
  final n = (v as num).toDouble();
  final s = n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
  return unit == null ? s : '$s $unit';
}

class _PhotoStrip extends StatefulWidget {
  const _PhotoStrip({required this.load});

  final Future<List<String>> Function() load;

  @override
  State<_PhotoStrip> createState() => _PhotoStripState();
}

class _PhotoStripState extends State<_PhotoStrip> {
  late final Future<List<String>> _urls = widget.load();

  void _open(String url, int index) => showDialog<void>(
        context: context,
        builder: (c) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  child: Image.network(url, semanticLabel: 'Photo ${index + 1} of this place, enlarged'),
                ),
              ),
              SafeArea(
                child: IconButton(
                  color: Colors.white,
                  tooltip: 'Close photo',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(c),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>>(
      future: _urls,
      builder: (context, snap) {
        final urls = snap.data ?? const [];
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.only(top: 12),
            child: SizedBox(height: 96, child: Center(child: CircularProgressIndicator())),
          );
        }
        if (urls.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SizedBox(
            height: 96,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: urls.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _open(urls[i], i),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    urls[i],
                    width: 96,
                    height: 96,
                    fit: BoxFit.cover,
                    semanticLabel: 'Photo ${i + 1} of this place',
                    errorBuilder: (_, _, _) => Container(
                      width: 96,
                      height: 96,
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      child: const Icon(Icons.broken_image),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
