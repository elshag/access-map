import 'package:flutter_map/flutter_map.dart';

import 'models.dart';

/// Backend boundary. [SupabaseRepository] talks to PostGIS; [DemoRepository]
/// keeps everything in memory so the app runs without a backend.
abstract class AccessRepository {
  /// Human-readable name shown in the app bar ("Live" / "Demo data").
  String get modeLabel;

  Future<List<MapNode>> nodesIn(LatLngBounds bounds);

  Future<SubmitResult> submit(ReportDraft draft);

  /// Short-lived URLs for the verified photos of [node] (empty when none).
  Future<List<String>> photoUrls(MapNode node);
}

/// Error shown to the person as-is (validation, rate limit, sign-in).
class RepositoryException implements Exception {
  RepositoryException(this.message);
  final String message;
  @override
  String toString() => message;
}
