import 'package:supabase_flutter/supabase_flutter.dart';

import 'repository.dart';

/// One report waiting for a moderator (photos to review, or a flagged report).
class QueueReport {
  QueueReport({
    required this.reportId,
    required this.nodeName,
    required this.featureType,
    required this.params,
    required this.photos,
    required this.createdAt,
    required this.seenAt,
    this.own = false,
    this.flagReason,
    this.distanceMeters,
    this.accuracyMeters,
  });

  final String reportId;
  final String nodeName;
  final String featureType;
  final Map<String, Object?> params;
  final List<String> photos;
  final DateTime createdAt;

  /// The report version as the server sent it; decisions quote it back so a
  /// report changed in the meantime is not approved unseen.
  final String seenAt;

  /// The moderator's own report: someone else must review it.
  final bool own;
  final String? flagReason;
  final double? distanceMeters;
  final double? accuracyMeters;

  factory QueueReport.fromJson(Map<String, dynamic> j) => QueueReport(
        reportId: j['report_id'] as String,
        nodeName: j['node_name'] as String,
        featureType: j['feature_type'] as String,
        params: (j['params'] as Map<String, dynamic>? ?? {}),
        photos: (j['photos'] as List? ?? const []).cast<String>(),
        createdAt: DateTime.parse(j['created_at'] as String),
        seenAt: j['created_at'] as String,
        own: j['own'] as bool? ?? false,
        flagReason: j['flag_reason'] as String?,
        distanceMeters: (j['distance_m'] as num?)?.toDouble(),
        accuracyMeters: (j['location_accuracy_m'] as num?)?.toDouble(),
      );
}

/// A place whose reports disagree, with the worker's reasons.
class DisputedPlace {
  DisputedPlace({required this.nodeName, required this.reporters, required this.issues});

  final String nodeName;
  final int reporters;

  /// One readable line per disagreeing parameter.
  final List<String> issues;

  factory DisputedPlace.fromJson(Map<String, dynamic> j) {
    final lines = <String>[];
    final issues = j['issues'] as Map<String, dynamic>? ?? {};
    for (final e in issues.entries) {
      for (final i in (e.value as List).cast<Map<String, dynamic>>()) {
        lines.add('${e.key} · ${i['param']}: ${i['reason']}');
      }
    }
    return DisputedPlace(
      nodeName: j['node_name'] as String,
      reporters: j['reporters'] as int? ?? 0,
      issues: lines,
    );
  }
}

class ModerationQueue {
  ModerationQueue({required this.photos, required this.flagged, required this.disputed});

  final List<QueueReport> photos;
  final List<QueueReport> flagged;
  final List<DisputedPlace> disputed;

  factory ModerationQueue.fromJson(Map<String, dynamic> j) => ModerationQueue(
        photos: [for (final x in j['photos'] as List) QueueReport.fromJson(x as Map<String, dynamic>)],
        flagged: [for (final x in j['flagged'] as List) QueueReport.fromJson(x as Map<String, dynamic>)],
        disputed: [for (final x in j['disputed'] as List) DisputedPlace.fromJson(x as Map<String, dynamic>)],
      );
}

/// Backend for moderators. Only exists in live mode.
abstract class ModerationApi {
  /// Signs in with a moderator account. Throws [RepositoryException] when the
  /// credentials are wrong or the account is not a moderator.
  Future<void> signIn(String email, String password);

  /// Ends the moderator session; the app continues as an anonymous reporter.
  Future<void> signOut();

  /// True when the current session belongs to a moderator.
  Future<bool> isModerator();

  Future<ModerationQueue> queue();

  /// [decision] is 'approved' or 'hidden'.
  Future<void> reviewPhotos(QueueReport report, String decision, {String? note});

  /// [decision] is 'accepted' or 'rejected' (a note is required to reject).
  Future<void> reviewReport(QueueReport report, String decision, {String? note});

  /// Signed URLs for photos, including ones still waiting for review.
  Future<List<String>> photoUrls(List<String> names);
}

class SupabaseModerationApi implements ModerationApi {
  SupabaseModerationApi(this.client, {required this.afterSignOut});

  final SupabaseClient client;

  /// Starts a fresh anonymous session so reporting keeps working.
  final Future<void> Function() afterSignOut;

  @override
  Future<void> signIn(String email, String password) async {
    try {
      await client.auth.signInWithPassword(email: email.trim(), password: password);
    } on AuthException catch (e) {
      throw RepositoryException(e.message);
    }
    if (!await isModerator()) {
      await signOut();
      throw RepositoryException('This account is not a moderator.');
    }
  }

  @override
  Future<void> signOut() async {
    await client.auth.signOut();
    await afterSignOut();
  }

  @override
  Future<bool> isModerator() async {
    final user = client.auth.currentUser;
    if (user == null || user.isAnonymous) return false;
    return await client.rpc('am_is_moderator') as bool;
  }

  @override
  Future<ModerationQueue> queue() async {
    try {
      final r = await client.rpc('am_mod_queue');
      return ModerationQueue.fromJson(r as Map<String, dynamic>);
    } on PostgrestException catch (e) {
      throw RepositoryException(e.message);
    }
  }

  @override
  Future<void> reviewPhotos(QueueReport r, String decision, {String? note}) =>
      _call('am_mod_review_photos', {
        'p_report_id': r.reportId,
        'p_seen_at': r.seenAt,
        'p_decision': decision,
        'p_note': note,
      });

  @override
  Future<void> reviewReport(QueueReport r, String decision, {String? note}) =>
      _call('am_mod_review_report', {
        'p_report_id': r.reportId,
        'p_seen_at': r.seenAt,
        'p_decision': decision,
        'p_note': note,
      });

  Future<void> _call(String fn, Map<String, Object?> params) async {
    try {
      await client.rpc(fn, params: params);
    } on PostgrestException catch (e) {
      throw RepositoryException(e.message);
    }
  }

  @override
  Future<List<String>> photoUrls(List<String> names) async {
    if (names.isEmpty) return const [];
    final results = await client.storage.from('report-photos').createSignedUrlsResult(names, 600);
    return [for (final r in results.whereType<SignedUrlSuccess>()) r.signedUrl];
  }
}
