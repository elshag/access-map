import 'package:flutter/widgets.dart';

import '../data/moderation.dart';
import '../data/needs.dart';
import '../data/repository.dart';
import '../ontology/rating_engine.dart';

/// App-wide state: backend, ontology and the person's needs.
class AppState extends ChangeNotifier {
  AppState({
    required this.engine,
    required this.repository,
    required this.prefs,
    this.moderation,
    this.showTiles = true,
  }) : _needs = prefs.needs;

  final RatingEngine engine;
  final AccessRepository repository;
  final Preferences prefs;
  final ModerationApi? moderation;

  /// Off in widget tests (no network).
  final bool showTiles;

  Set<Need> _needs;
  Set<Need> get needs => _needs;

  set needs(Set<Need> value) {
    _needs = value;
    prefs.needs = value;
    notifyListeners();
  }

  bool get introSeen => prefs.introSeen;

  void finishIntro(Set<Need> chosen) {
    prefs.introSeen = true;
    needs = chosen;
  }

  /// "wheelchair users and people with a stroller", or null with no needs.
  String? get needsPhrase {
    final list = [for (final n in Need.values) if (_needs.contains(n)) n.people];
    if (list.isEmpty) return null;
    if (list.length == 1) return list.single;
    return '${list.sublist(0, list.length - 1).join(', ')} and ${list.last}';
  }

  /// Bumped after a report or a moderation decision so screens reload.
  int _revision = 0;
  int get revision => _revision;
  void dataChanged() {
    _revision++;
    notifyListeners();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Without listening (for callbacks).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
