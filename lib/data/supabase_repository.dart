import 'dart:math';

import 'package:flutter_map/flutter_map.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'repository.dart';

class SupabaseRepository implements AccessRepository {
  SupabaseRepository(this.client);

  final SupabaseClient client;

  static const photoBucket = 'report-photos';
  final _random = Random.secure();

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
    final uploaded = <String>[];
    try {
      // photos first: the report references them by path
      for (final photo in d.photos) {
        // random name, no user id: photo lists must not link a person's reports
        final path = '${_randomName()}.jpg';
        await client.storage.from(photoBucket).uploadBinary(
              path,
              photo.jpeg,
              fileOptions: const FileOptions(contentType: 'image/jpeg'),
            );
        uploaded.add(path);
      }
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
        'p_photos': uploaded,
      });
      return SubmitResult.fromJson(result as Map<String, dynamic>);
    } on PostgrestException catch (e) {
      // uploads of a rejected report stay private and unreferenced
      // am_sanitize / am_submit_report raise readable messages
      throw RepositoryException(e.message);
    } on StorageException catch (e) {
      throw RepositoryException('Could not upload the photo: ${e.message}');
    }
  }

  @override
  Future<List<String>> photoUrls(MapNode node) async {
    if (node.photos.isEmpty) return const [];
    final results = await client.storage
        .from(photoBucket)
        .createSignedUrlsResult(node.photos, 3600);
    // a photo its owner deleted is simply skipped
    return [for (final r in results.whereType<SignedUrlSuccess>()) r.signedUrl];
  }

  String _randomName() =>
      List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
