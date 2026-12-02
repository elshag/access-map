import 'package:shared_preferences/shared_preferences.dart';

import '../ontology/ontology.dart';
import 'models.dart';

/// What the person needs to get in. It decides which features matter for
/// the status shown to them; the ontology and its rules do not change.
enum Need {
  wheelchair('Wheelchair', 'wheelchair users', {'ramp', 'entrance', 'sidewalk', 'toilet', 'parking'}),
  walkingAid('Walking aid', 'people with a walking aid', {'ramp', 'entrance', 'sidewalk', 'toilet'}),
  stroller('Stroller', 'people with a stroller', {'ramp', 'entrance', 'sidewalk'}),
  lowVision('Low vision', 'people with low vision', {'tactile_paving', 'sidewalk', 'entrance'});

  const Need(this.label, this.people, this.features);

  final String label;

  /// Used in "Accessible for …".
  final String people;

  /// Feature types (ontology keys) that matter for this need.
  final Set<String> features;
}

/// Saved choices: needs and whether the intro was seen.
class Preferences {
  Preferences(this._prefs);

  final SharedPreferences? _prefs;

  static Future<Preferences> load() async {
    try {
      return Preferences(await SharedPreferences.getInstance());
    } catch (_) {
      return Preferences(null); // tests and unsupported platforms: in memory
    }
  }

  Set<Need> _memNeeds = {};
  bool _memSeen = false;

  Set<Need> get needs {
    final saved = _prefs?.getStringList('needs');
    if (saved == null) return _memNeeds;
    return {for (final n in Need.values) if (saved.contains(n.name)) n};
  }

  set needs(Set<Need> value) {
    _memNeeds = value;
    _prefs?.setStringList('needs', [for (final n in value) n.name]);
  }

  bool get introSeen => _prefs?.getBool('intro_seen') ?? _memSeen;

  set introSeen(bool v) {
    _memSeen = v;
    _prefs?.setBool('intro_seen', v);
  }
}

/// The four states a person sees. Shape and icon carry the meaning too,
/// never colour alone.
enum PlaceStatus { accessible, partial, notAccessible, unknown }

/// Score and status of a place for the chosen needs: the mean of the
/// verified feature scores that matter for them. Falls back to the overall
/// rating when none of those features was checked.
({int? score, PlaceStatus status, bool forNeeds}) statusFor(
    MapNode node, Set<Need> needs, Ontology ontology) {
  if (node.isPending || node.rating == null) {
    return (score: null, status: PlaceStatus.unknown, forNeeds: false);
  }
  final wanted = {for (final n in needs) ...n.features};
  final relevant = [
    for (final e in node.featureScores.entries)
      if (wanted.contains(e.key)) e.value,
  ];
  final forNeeds = relevant.isNotEmpty;
  final score = forNeeds ? (relevant.reduce((a, b) => a + b) / relevant.length).round() : node.rating!;
  return (score: score, status: statusOfBand(ontology.bandFor(score)?.id), forNeeds: forNeeds);
}

/// Ontology band id ('accessible', 'partial', 'inaccessible') to status.
PlaceStatus statusOfBand(String? band) => switch (band) {
      'accessible' => PlaceStatus.accessible,
      'partial' => PlaceStatus.partial,
      'inaccessible' => PlaceStatus.notAccessible,
      _ => PlaceStatus.unknown,
    };
