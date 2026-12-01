import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/demo_repository.dart';
import 'data/repository.dart';
import 'data/supabase_repository.dart';
import 'ontology/ontology.dart';
import 'ontology/rating_engine.dart';
import 'ui/map_screen.dart';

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
  if (supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty) {
    await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseKey);
    final live = SupabaseRepository(Supabase.instance.client);
    try {
      await live.ensureSignedIn();
    } catch (_) {
      // reading the map works without a session; submit retries sign-in
    }
    repository = live;
  } else {
    repository = DemoRepository(
      engine,
      await rootBundle.loadString('assets/demo/facilities.geojson'),
    );
  }

  runApp(AccessMapApp(engine: engine, repository: repository));
}

class AccessMapApp extends StatelessWidget {
  const AccessMapApp({
    super.key,
    required this.engine,
    required this.repository,
    this.showTiles = true,
  });

  final RatingEngine engine;
  final AccessRepository repository;
  final bool showTiles;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Access Map',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1565C0), useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1565C0),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: MapScreen(engine: engine, repository: repository, showTiles: showTiles),
    );
  }
}
