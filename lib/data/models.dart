import 'package:latlong2/latlong.dart';

import 'photos.dart';

const facilityCategories = <String, String>{
  'hospital': 'Hospital',
  'clinic': 'Clinic / polyclinic',
  'pharmacy': 'Pharmacy',
  'dental': 'Dental clinic',
  'laboratory': 'Laboratory',
  'other': 'Other',
};

/// A place on the map, parsed from a GeoJSON Feature (am_nodes_geojson).
class MapNode {
  MapNode({
    required this.id,
    required this.name,
    required this.category,
    required this.position,
    required this.source,
    required this.status,
    this.rating,
    this.ratingBand,
    this.featureScores = const {},
    this.consensus = const {},
    this.reporterCount = 0,
    this.photos = const [],
    this.verifiedAt,
  });

  final String id;
  final String name;
  final String category;
  final LatLng position;

  /// 'dataset' (reference data) or 'crowd' (created by a report).
  final String source;

  /// 'published' or 'pending' (waiting for the verification worker).
  final String status;
  final int? rating;
  final String? ratingBand;
  final Map<String, int> featureScores;
  final Map<String, Map<String, Object>> consensus;
  final int reporterCount;

  /// Storage paths of photos from verified reports (newest first).
  final List<String> photos;

  /// When the worker last verified the place (null for reference data).
  final DateTime? verifiedAt;

  bool get isPending => status == 'pending';

  factory MapNode.fromGeoJson(Map<String, dynamic> feature) {
    final geometry = feature['geometry'] as Map<String, dynamic>;
    if (geometry['type'] != 'Point') {
      throw FormatException('Expected a Point, got ${geometry['type']}');
    }
    final coords = (geometry['coordinates'] as List).cast<num>();
    final p = feature['properties'] as Map<String, dynamic>;
    return MapNode(
      id: feature['id'] as String,
      name: p['name'] as String,
      category: p['category'] as String? ?? 'other',
      // GeoJSON order is [longitude, latitude]
      position: LatLng(coords[1].toDouble(), coords[0].toDouble()),
      source: p['source'] as String,
      status: p['status'] as String,
      rating: p['rating'] as int?,
      ratingBand: p['rating_band'] as String?,
      featureScores: (p['feature_scores'] as Map<String, dynamic>? ?? {})
          .map((k, v) => MapEntry(k, (v as num).toInt())),
      consensus: (p['consensus'] as Map<String, dynamic>? ?? {}).map(
        (k, v) => MapEntry(k, (v as Map<String, dynamic>).cast<String, Object>()),
      ),
      reporterCount: p['reporter_count'] as int? ?? 0,
      photos: (p['photos'] as List? ?? const []).cast<String>(),
      verifiedAt: DateTime.tryParse(p['verified_at'] as String? ?? ''),
    );
  }

  Map<String, dynamic> toGeoJson() => {
        'type': 'Feature',
        'id': id,
        'geometry': {
          'type': 'Point',
          'coordinates': [position.longitude, position.latitude],
        },
        'properties': {
          'name': name,
          'category': category,
          'source': source,
          'status': status,
          'rating': rating,
          'rating_band': ratingBand,
          'feature_scores': featureScores,
          'consensus': consensus,
          'reporter_count': reporterCount,
          'photos': photos,
          'verified_at': verifiedAt?.toIso8601String(),
        },
      };
}

/// What the person filled in on the report form.
class ReportDraft {
  ReportDraft({
    required this.featureType,
    required this.params,
    required this.pin,
    this.nodeId,
    this.newPlaceName,
    this.newPlaceCategory = 'other',
    this.deviceLocation,
    this.accuracyMeters,
    this.photos = const [],
  });

  final String featureType;
  final Map<String, Object> params;
  final LatLng pin;
  final String? nodeId;
  final String? newPlaceName;
  final String newPlaceCategory;
  final LatLng? deviceLocation;
  final double? accuracyMeters;

  /// Optional evidence, at most [maxPhotosPerReport], metadata already removed.
  final List<ReportPhoto> photos;
}

class SubmitResult {
  SubmitResult({
    required this.nodeId,
    required this.status,
    this.score,
    this.flagReason,
    this.distanceMeters,
    this.photoCount = 0,
  });

  final String nodeId;

  /// 'accepted' or 'flagged'.
  final String status;
  final int? score;
  final String? flagReason;
  final double? distanceMeters;
  final int photoCount;

  factory SubmitResult.fromJson(Map<String, dynamic> j) => SubmitResult(
        nodeId: j['node_id'] as String,
        status: j['status'] as String,
        score: j['score'] as int?,
        flagReason: j['flag_reason'] as String?,
        distanceMeters: (j['distance_m'] as num?)?.toDouble(),
        photoCount: j['photo_count'] as int? ?? 0,
      );

  String get explanation => switch (flagReason) {
        null when photoCount > 0 =>
          'Thanks! Your report counts toward verification. Your '
              '${photoCount == 1 ? 'photo' : 'photos'} will be shown once the place is verified.',
        null => 'Thanks! Your report counts toward verification.',
        'too_far' =>
          'Saved, but you were ${distanceMeters?.round() ?? '?'} m away, so it '
              'will not count. Report from the place itself.',
        'no_location' =>
          'Saved, but without your location it cannot be verified.',
        'low_accuracy' =>
          'Saved, but your GPS accuracy was too low to verify it.',
        final other => 'Saved but flagged: $other',
      };
}
