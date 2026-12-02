import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/demo_repository.dart';
import 'data/moderation.dart';
import 'data/needs.dart';
import 'data/repository.dart';
import 'data/supabase_repository.dart';
import 'ontology/ontology.dart';
import 'ontology/rating_engine.dart';
import 'ui/app_state.dart';
import 'ui/home_shell.dart';
import 'ui/theme.dart';

// Pass with --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
// (the project's publishable key). Without them the app uses demo data.
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final engine = RatingEngine(
    Ontology.parse(await rootBundle.loadString('ontology/accessibility.jsonld')),
  );

  AccessRepository repository;
  ModerationApi? moderation;
  if (supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty) {
    await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseKey);
    final live = SupabaseRepository(Supabase.instance.client);
    try {
      await live.ensureSignedIn();
    } catch (_) {
      // reading the map works without a session; submit retries sign-in
    }
    repository = live;
    moderation = SupabaseModerationApi(Supabase.instance.client, afterSignOut: live.ensureSignedIn);
  } else {
    repository = DemoRepository(
      engine,
      await rootBundle.loadString('assets/demo/facilities.geojson'),
    );
  }

  runApp(AccessMapApp(
    engine: engine,
    repository: repository,
    moderation: moderation,
    prefs: await Preferences.load(),
  ));
}

class AccessMapApp extends StatefulWidget {
  const AccessMapApp({
    super.key,
    required this.engine,
    required this.repository,
    this.showTiles = true,
    this.moderation,
    this.prefs,
  });

  final RatingEngine engine;
  final AccessRepository repository;
  final bool showTiles;
  final ModerationApi? moderation;

  /// Saved needs and intro state; in memory when null (tests).
  final Preferences? prefs;

  @override
  State<AccessMapApp> createState() => _AccessMapAppState();
}

class _AccessMapAppState extends State<AccessMapApp> {
  late final AppState _state = AppState(
    engine: widget.engine,
    repository: widget.repository,
    prefs: widget.prefs ?? Preferences(null),
    moderation: widget.moderation,
    showTiles: widget.showTiles,
  );

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: MaterialApp(
        title: 'Access Map',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        home: const HomeShell(),
      ),
    );
  }
}
