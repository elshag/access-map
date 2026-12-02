import 'package:flutter/material.dart';

import 'app_state.dart';
import 'list_screen.dart';
import 'map_screen.dart';
import 'me_screen.dart';
import 'onboarding_screen.dart';
import 'place_actions.dart';

/// Map · List · Report · Me. Report is an action, not a tab.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  bool _locating = false;

  Future<void> _report() async {
    if (_locating) return; // one wizard at a time
    setState(() => _locating = true);
    try {
      await reportWhereIAm(context);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.introSeen) return const OnboardingScreen();
    return Scaffold(
      // IndexedStack keeps the map and list where the person left them
      body: IndexedStack(index: _tab, children: const [MapScreen(), ListScreen(), MeScreen()]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab == 2 ? 3 : _tab,
        onDestinationSelected: (i) {
          if (i == 2) {
            _report();
            return;
          }
          setState(() => _tab = i == 3 ? 2 : i);
        },
        destinations: [
          const NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map_rounded), label: 'Map'),
          const NavigationDestination(icon: Icon(Icons.list_rounded), label: 'Nearby'),
          NavigationDestination(
            icon: Container(
              width: 56,
              height: 36,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(18),
              ),
              child: _locating
                  ? Padding(
                      padding: const EdgeInsets.all(9),
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Theme.of(context).colorScheme.onPrimary),
                    )
                  : Icon(Icons.add_rounded, color: Theme.of(context).colorScheme.onPrimary),
            ),
            label: 'Report',
            tooltip: 'Report the place where I am',
          ),
          const NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Me'),
        ],
      ),
    );
  }
}
