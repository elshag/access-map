import 'dart:io';

import 'package:access_map/data/demo_repository.dart';
import 'package:access_map/data/models.dart';
import 'package:access_map/data/repository.dart';
import 'package:access_map/ontology/ontology.dart';
import 'package:access_map/ontology/rating_engine.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  late DemoRepository repo;
  final everywhere = LatLngBounds(const LatLng(-89, -179), const LatLng(89, 179));
  const hospital = LatLng(40.1811, 44.5126); // demo-1

  setUp(() {
    final engine = RatingEngine(Ontology.parse(File('ontology/accessibility.jsonld').readAsStringSync()));
    repo = DemoRepository(engine, File('assets/demo/facilities.geojson').readAsStringSync());
  });

  test('ratings are computed from the ontology, not stored in the data', () async {
    final nodes = {for (final n in await repo.nodesIn(everywhere)) n.id: n};
    expect(nodes['demo-1']!.rating, 100);
    expect(nodes['demo-1']!.ratingBand, 'accessible');
    expect(nodes['demo-3']!.ratingBand, 'inaccessible');
    expect(nodes['demo-5']!.rating, isNull);
  });

  test('a pin near an existing place joins it instead of creating a duplicate', () async {
    final r = await repo.submit(ReportDraft(
      featureType: 'entrance',
      params: {'step_free': true},
      pin: const LatLng(40.18115, 44.51262), // a few metres away
      deviceLocation: hospital,
    ));
    expect(r.nodeId, 'demo-1');
    expect(r.status, 'accepted');
  });

  test('a report sent from far away is flagged', () async {
    final r = await repo.submit(ReportDraft(
      featureType: 'entrance',
      params: {'step_free': true},
      pin: hospital,
      nodeId: 'demo-1',
      deviceLocation: const LatLng(40.20, 44.55),
    ));
    expect(r.status, 'flagged');
    expect(r.flagReason, 'too_far');
  });

  test('a new place stays pending until verification', () async {
    final r = await repo.submit(ReportDraft(
      featureType: 'ramp',
      params: {'running_slope_pct': 10.0},
      pin: const LatLng(40.16, 44.48),
      newPlaceName: 'New clinic',
      deviceLocation: const LatLng(40.16, 44.48),
    ));
    expect(r.score, 0);
    final created = (await repo.nodesIn(everywhere)).firstWhere((n) => n.id == r.nodeId);
    expect(created.isPending, isTrue);
    expect(created.rating, isNull);
  });

  test('empty and implausible reports are refused', () async {
    expect(
      () => repo.submit(ReportDraft(featureType: 'ramp', params: {}, pin: hospital, nodeId: 'demo-1')),
      throwsA(isA<RepositoryException>()),
    );
    expect(
      () => repo.submit(ReportDraft(
          featureType: 'ramp', params: {'running_slope_pct': 90.0}, pin: hospital, nodeId: 'demo-1')),
      throwsA(isA<RepositoryException>()),
    );
  });

  test('GeoJSON round trip keeps [lng, lat] order', () {
    final n = MapNode(
      id: 'x', name: 'X', category: 'clinic', position: hospital, source: 'crowd', status: 'pending');
    final back = MapNode.fromGeoJson(n.toGeoJson());
    expect(back.position, hospital);
    expect((n.toGeoJson()['geometry'] as Map)['coordinates'], [44.5126, 40.1811]);
  });
}
