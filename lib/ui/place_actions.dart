import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/location.dart';
import '../data/models.dart';
import '../data/needs.dart';
import 'app_state.dart';
import 'node_sheet.dart';
import 'report_wizard.dart';

/// Opens the place card as a sheet over the current screen.
Future<void> openPlace(BuildContext context, MapNode node) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => NodeSheet(
      node: node,
      onReport: () {
        Navigator.pop(c);
        startReport(context, pin: node.position, node: node);
      },
    ),
  );
}

/// Starts the report wizard for an existing place or a new pin.
Future<void> startReport(
  BuildContext context, {
  required LatLng pin,
  MapNode? node,
  Future<DeviceFix?> Function()? locate,
}) async {
  final app = AppScope.read(context);
  final sent = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => ReportWizard(
        engine: app.engine,
        repository: app.repository,
        pin: pin,
        node: node,
        locate: locate ?? currentFix,
      ),
    ),
  );
  if (sent == true) app.dataChanged();
}

/// "Report" in the tab bar: where the person stands. A place already on
/// the map within 30 m is reported instead of creating a duplicate.
Future<void> reportWhereIAm(BuildContext context) async {
  final app = AppScope.read(context);
  final messenger = ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(
      duration: Duration(seconds: 20),
      content: Row(children: [
        SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(width: 14),
        Text('Finding where you are…'),
      ]),
    ));
  final fix = await currentFix();
  messenger.hideCurrentSnackBar();
  if (!context.mounted) return;
  if (fix == null) {
    messenger.showSnackBar(const SnackBar(
      content: Text('Location is off. On the map, press and hold the place to report it.'),
    ));
    return;
  }
  MapNode? here;
  try {
    const d = 0.0006; // about 60 m box
    final p = fix.position;
    final near = await app.repository.nodesIn(
      LatLngBounds(LatLng(p.latitude - d, p.longitude - d), LatLng(p.latitude + d, p.longitude + d)),
    );
    var best = matchRadiusMeters;
    for (final n in near) {
      final m = const Distance()(p, n.position);
      if (m <= best) {
        best = m;
        here = n;
      }
    }
  } catch (_) {
    // offline: report as a new place; the server still matches within 30 m
  }
  if (!context.mounted) return;
  await startReport(context, pin: fix.position, node: here);
}

/// Same radius the server uses to join a report to an existing place.
const matchRadiusMeters = 30.0;

/// Walking directions in the phone's maps app.
Future<void> openDirections(BuildContext context, MapNode node) async {
  final lat = node.position.latitude, lng = node.position.longitude;
  final uri = defaultTargetPlatform == TargetPlatform.iOS
      ? Uri.parse('https://maps.apple.com/?daddr=$lat,$lng&dirflg=w')
      : Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=walking');
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open a maps app.')));
  }
}

Future<void> sharePlace(BuildContext context, MapNode node, ({int? score, PlaceStatus status, bool forNeeds}) s) {
  final lat = node.position.latitude, lng = node.position.longitude;
  final verdict = switch (s.status) {
    PlaceStatus.accessible => 'accessible',
    PlaceStatus.partial => 'partly accessible',
    PlaceStatus.notAccessible => 'not accessible',
    PlaceStatus.unknown => 'not checked yet',
  };
  final score = s.score == null ? '' : ' (${s.score}/100)';
  final box = context.findRenderObject() as RenderBox?;
  return SharePlus.instance.share(ShareParams(
    // iPad shows the share sheet as a popover anchored here
    sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    text: '${node.name} is $verdict$score on Access Map.\n'
        'https://www.openstreetmap.org/?mlat=$lat&mlon=$lng#map=19/$lat/$lng',
  ));
}

String distanceText(double meters) =>
    meters < 1000 ? '${(meters / 10).round() * 10} m' : '${(meters / 1000).toStringAsFixed(1)} km';

String agoText(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 60) return 'just now';
  if (d.inHours < 24) return '${d.inHours}\u00A0h ago'; // keep "1 h" together
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 30) return '${d.inDays} days ago';
  final months = (d.inDays / 30).floor();
  return months == 1 ? 'a month ago' : '$months months ago';
}
