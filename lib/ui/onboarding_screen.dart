import 'package:flutter/material.dart';

import '../data/needs.dart';
import 'app_state.dart';
import 'me_screen.dart';
import 'needs_picker.dart';

/// First launch: what the symbols mean, then what to check for.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _page = 0;
  Set<Need> _needs = {Need.wheelchair};

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final first = _page == 0;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                children: [
                  Text('${_page + 1} of 2', style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Semantics(
                    header: true,
                    child: Text(first ? 'Know before you go' : 'What should we check for you?',
                        style: text.headlineMedium?.copyWith(fontSize: 30)),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    first
                        ? 'Clinics, hospitals and pharmacies on the map show whether you can get in. '
                            'Each status has its own shape, so you never need to tell colours apart.'
                        : 'Pick any. The map rates places on what matters for you. You can change this later in Me.',
                    style: text.bodyLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  if (first) const Legend() else NeedsGrid(selected: _needs, onChanged: (v) => setState(() => _needs = v)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Row(
                children: [
                  if (!first) ...[
                    Expanded(
                      flex: 2,
                      child: TextButton(onPressed: () => setState(() => _page = 0), child: const Text('Back')),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    flex: 3,
                    child: FilledButton(
                      onPressed: first
                          ? () => setState(() => _page = 1)
                          : () => AppScope.read(context).finishIntro(_needs),
                      child: Text(first ? 'Continue' : 'Start'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
