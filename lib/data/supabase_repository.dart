import 'package:flutter_map/flutter_map.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'repository.dart';

class SupabaseRepository implements AccessRepository {
  SupabaseRepository(this.client);

  final SupabaseClient client;

  @override
  String get modeLabel => 'Live';

  /// Every person gets an anonymous account so the worker can count
  /// distinct reporters without collecting names or emails.
  Future<void> ensureSignedIn() async {
    if (client.auth.currentSession == null) {
      await client.auth.signInAnonymously();
    }
  }

  @override
  Future<List<MapNode>> nodesIn(LatLngBounds bounds) async {
    final result = await client.rpc('am_nodes_geojson', params: {
      'p_min_lng': bounds.west,
      'p_min_lat': bounds.south,
      'p_max_lng': bounds.east,
      'p_max_lat': bounds.north,
    });
    final features = (result as Map<String, dynamic>)['features'] as List;
    return features
        .map((f) => MapNode.fromGeoJson(f as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<SubmitResult> submit(ReportDraft d) async {
    await ensureSignedIn();
    try {
      final result = await client.rpc('am_submit_report', params: {
        'p_feature': d.featureType,
        'p_params': d.params,
        'p_pin_lat': d.pin.latitude,
        'p_pin_lng': d.pin.longitude,
        'p_node_id': d.nodeId,
        'p_name': d.newPlaceName,
        'p_category': d.newPlaceCategory,
        'p_device_lat': d.deviceLocation?.latitude,
        'p_device_lng': d.deviceLocation?.longitude,
        'p_accuracy_m': d.accuracyMeters,
      });
      return SubmitResult.fromJson(result as Map<String, dynamic>);
    } on PostgrestException catch (e) {
      // am_sanitize / am_submit_report raise readable messages
      throw RepositoryException(e.message);
    }
  }
}
