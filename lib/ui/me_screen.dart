import 'package:flutter/material.dart';

import '../data/needs.dart';
import 'app_state.dart';
import 'moderator_screen.dart';
import 'needs_picker.dart';
import 'status.dart';
import 'theme.dart';

/// Settings that matter: needs, what the map symbols mean, moderation.
class MeScreen extends StatelessWidget {
  const MeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final text = Theme.of(context).textTheme;
    final c = context.colors;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Semantics(header: true, child: Text('Me', style: text.headlineMedium)),
            const SizedBox(height: 20),
            Text('What should we check for you?', style: text.titleMedium),
            const SizedBox(height: 4),
            Text('Places are rated on the features that matter for your choice.', style: text.bodyMedium),
            const SizedBox(height: 12),
            NeedsGrid(selected: app.needs, onChanged: (v) => app.needs = v),
            const SizedBox(height: 28),
            Text('What the map shows', style: text.titleMedium),
            const SizedBox(height: 10),
            const Legend(),
            const SizedBox(height: 28),
            Text('About the ratings', style: text.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Scores use international accessibility rules (ADA 2010). A place gets a rating only '
              'when 3 people report the same thing. Photos show after a moderator checks them. '
              'Your location is used only when you send a report, and is deleted after checking.',
              style: text.bodyMedium,
            ),
            if (app.moderation == null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(Icons.science_outlined, size: 18, color: c.muted),
                  const SizedBox(width: 6),
                  Expanded(child: Text('Demo data, not the live map', style: text.bodySmall)),
                ],
              ),
            ],
            if (app.moderation != null) ...[
              const SizedBox(height: 32),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: c.muted, alignment: Alignment.centerLeft),
                icon: const Icon(Icons.admin_panel_settings_outlined),
                label: const Text('Moderator sign-in'),
                onPressed: () async {
                  await openModeration(context, app.moderation!, app.engine.ontology);
                  app.dataChanged(); // decisions can change what the map shows
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The four statuses with their shapes, used in onboarding and Me.
class Legend extends StatelessWidget {
  const Legend({super.key});

  static const _items = [
    (PlaceStatus.accessible, 'You can get in'),
    (PlaceStatus.partial, 'Some barriers'),
    (PlaceStatus.notAccessible, 'Hard to get in'),
    (PlaceStatus.unknown, 'No one has checked'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        for (final (status, hint) in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.card)),
              child: Row(
                children: [
                  StatusPin(status: status, icon: Icons.local_hospital_rounded),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(StatusStyle.of(context, status).label,
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: context.colors.ink)),
                        Text(hint, style: Theme.of(context).textTheme.bodyMedium),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
