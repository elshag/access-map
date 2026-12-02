import 'dart:convert';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../ontology/rating_engine.dart';
import 'models.dart';
import 'photos.dart';
import 'repository.dart';

/// In-memory backend that mirrors the server rules (sanitize, score,
/// distance check, matching radius) so the app works offline. It never
/// publishes new places: that needs several real reporters and the worker.
class DemoRepository implements AccessRepository {
  DemoRepository(this.engine, String geojson) {
    final fc = jsonDecode(geojson) as Map<String, dynamic>;
    for (final f in fc['features'] as List) {
      final node = MapNode.fromGeoJson(f as Map<String, dynamic>);
      _nodes[node.id] = _rated(node);
    }
  }

  static const matchRadiusMeters = 30.0;
  static const maxReportDistanceMeters = 150.0;
  static const minReporters = 3;

  final RatingEngine engine;
  final _nodes = <String, MapNode>{};
  final _distance = const Distance();
  var _nextId = 1;

  @override
  String get modeLabel => 'Demo data';

  /// Scores come from the ontology, never from the data file.
  MapNode _rated(MapNode n) {
    final scores = <String, int>{
      for (final e in n.consensus.entries) e.key: ?engine.evaluate(e.key, e.value).score,
    };
    final rating = engine.facilityRating(scores.values);
    return MapNode(
      id: n.id,
      name: n.name,
      category: n.category,
      position: n.position,
      source: n.source,
      status: n.status,
      rating: rating,
      ratingBand: engine.ontology.bandFor(rating)?.id,
      featureScores: scores,
      consensus: n.consensus,
      reporterCount: n.reporterCount,
    );
  }

  @override
  Future<List<MapNode>> nodesIn(LatLngBounds bounds) async =>
      _nodes.values.where((n) => bounds.contains(n.position)).toList();

  @override
  Future<SubmitResult> submit(ReportDraft d) async {
    if (d.photos.length > maxPhotosPerReport) {
      throw RepositoryException('At most $maxPhotosPerReport photos per report');
    }
    final clean = _sanitize(d);
    final node = _findOrCreateNode(d);

    String? flag;
    double? dist;
    if (d.deviceLocation == null) {
      flag = 'no_location';
    } else {
      dist = _distance(d.deviceLocation!, node.position);
      if (dist > maxReportDistanceMeters) flag = 'too_far';
    }
    return SubmitResult(
      nodeId: node.id,
      status: flag == null ? 'accepted' : 'flagged',
      score: engine.evaluate(d.featureType, clean).score,
      flagReason: flag,
      distanceMeters: dist,
      photoCount: d.photos.length,
    );
  }

  /// Demo places have no photos, and demo reports are never verified, so
  /// their photos are never shown (same rule as the server).
  @override
  Future<List<String>> photoUrls(MapNode node) async => const [];

  Map<String, Object> _sanitize(ReportDraft d) {
    try {
      final clean = engine.sanitize(d.featureType, d.params);
      if (clean.isEmpty) {
        throw RepositoryException('Fill in at least one measurement');
      }
      return clean;
    } on InvalidReport catch (e) {
      throw RepositoryException(e.message);
    }
  }

  MapNode _findOrCreateNode(ReportDraft d) {
    if (d.nodeId != null) {
      final n = _nodes[d.nodeId];
      if (n == null) throw RepositoryException('Place not found');
      return n;
    }
    MapNode? nearest;
    var best = double.infinity;
    for (final n in _nodes.values) {
      final m = _distance(n.position, d.pin);
      if (m <= matchRadiusMeters && m < best) {
        best = m;
        nearest = n;
      }
    }
    if (nearest != null) return nearest;

    final name = d.newPlaceName?.trim() ?? '';
    if (name.length < 2) throw RepositoryException('Name the new place');
    final created = MapNode(
      id: 'local-${_nextId++}',
      name: name,
      category: d.newPlaceCategory,
      position: d.pin,
      source: 'crowd',
      status: 'pending',
      reporterCount: 1,
    );
    _nodes[created.id] = created;
    return created;
  }
}
