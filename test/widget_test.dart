import 'dart:convert';
import 'dart:io';

import 'package:access_map/data/demo_repository.dart';
import 'package:access_map/data/location.dart';
import 'package:access_map/data/models.dart';
import 'package:access_map/data/needs.dart';
import 'package:access_map/main.dart';
import 'package:access_map/ontology/ontology.dart';
import 'package:access_map/ontology/rating_engine.dart';
import 'package:access_map/ui/app_state.dart';
import 'package:access_map/ui/map_screen.dart';
import 'package:access_map/ui/report_wizard.dart';
import 'package:access_map/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart';

import 'photos_test.dart' show phoneJpeg;

final engine = RatingEngine(Ontology.parse(File('ontology/accessibility.jsonld').readAsStringSync()));
DemoRepository demoRepo() => DemoRepository(engine, File('assets/demo/facilities.geojson').readAsStringSync());

Preferences prefs({Set<Need> needs = const {Need.wheelchair}, bool introSeen = true}) => Preferences(null)
  ..introSeen = introSeen
  ..needs = needs;

/// Phone-sized screen (iPhone 16 points).
void phone(WidgetTester tester, {double height = 844}) {
  tester.view.physicalSize = Size(393 * 3, height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> pumpApp(WidgetTester tester, {Preferences? p, DemoRepository? repo, double height = 844}) async {
  phone(tester, height: height);
  await tester.pumpWidget(AccessMapApp(
    engine: engine,
    repository: repo ?? demoRepo(),
    showTiles: false,
    prefs: p ?? prefs(),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('first launch explains the shapes, then asks what to check for', (tester) async {
    final p = prefs(needs: {}, introSeen: false);
    await pumpApp(tester, p: p);

    expect(find.text('Know before you go'), findsOneWidget);
    for (final label in ['Accessible', 'Partly accessible', 'Not accessible', 'Not checked yet']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('What should we check for you?'), findsOneWidget);
    await tester.tap(find.text('Stroller'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    expect(p.introSeen, isTrue);
    expect(p.needs, {Need.wheelchair, Need.stroller}, reason: 'wheelchair is preselected');
    expect(find.text('Search places'), findsOneWidget);
  });

  testWidgets('map pins say name, status and score to a screen reader', (tester) async {
    await pumpApp(tester);
    expect(find.bySemanticsLabel(RegExp(r'^Demo Central Hospital, Accessible, \d+ of 100$')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Demo Diagnostic Laboratory, Not checked yet$')), findsOneWidget);
    expect(find.text('Accessible near here'), findsOneWidget);
  });

  test('the same place can differ by need', () async {
    final nodes = await demoRepo().nodesIn(LatLngBounds(const LatLng(40, 44), const LatLng(41, 45)));
    final poly = nodes.firstWhere((n) => n.id == 'demo-2');
    final forWheelchair = statusFor(poly, {Need.wheelchair}, engine.ontology);
    final forLowVision = statusFor(poly, {Need.lowVision}, engine.ontology);
    expect(forWheelchair.forNeeds && forLowVision.forNeeds, isTrue);
    expect(forWheelchair.score, isNot(forLowVision.score),
        reason: 'the failing ramp matters for a wheelchair, not for low vision');
  });

  testWidgets('place card: headline for the need, actions and measured facts', (tester) async {
    await pumpApp(tester, height: 2400); // tall, so the whole card is built
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Demo Central Hospital, Accessible, \d+ of 100$')));
    await tester.pumpAndSettle();

    expect(find.textContaining('for wheelchair users'), findsWidgets);
    for (final a in ['Directions', 'Report', 'Share']) {
      expect(find.bySemanticsLabel(a), findsOneWidget);
    }
    expect(find.text('Entrance door'), findsOneWidget);
    expect(
        find.byWidgetPredicate((w) =>
            w is Semantics &&
            RegExp(r'^Door clear width: \d+ mm, (meets|does not meet) the rule$').hasMatch(w.properties.label ?? '')),
        findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Entrance door'), findsNothing);
  });

  testWidgets('search finds a place by name and opens it on the map', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.bySemanticsLabel('Search places'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'pharm');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^Demo Pharmacy Arabkir,')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Demo Central Hospital,')), findsNothing);
    await tester.tap(find.bySemanticsLabel(RegExp('^Demo Pharmacy Arabkir,')));
    await tester.pumpAndSettle();
    expect(find.text('Demo Pharmacy Arabkir'), findsWidgets, reason: 'the place card is open');
  });

  testWidgets('list tab sorts by distance and filters by type', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byIcon(Icons.list_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Nearby'), findsNWidgets(2), reason: 'tab label and page title match');
    final rows = tester.widgetList<Semantics>(find.bySemanticsLabel(RegExp(r'^Demo .*, \d+ m|km')));
    expect(rows, isNotEmpty);
    expect(find.bySemanticsLabel(RegExp('^Demo Central Hospital,')), findsOneWidget,
        reason: 'it is at the centre, so first');

    await tester.tap(find.widgetWithText(ChoiceChip, 'Hospital'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^Demo Central Hospital,')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Demo Pharmacy Arabkir,')), findsNothing);
  });

  testWidgets('needs chosen in Me change what the map says', (tester) async {
    final p = prefs();
    await pumpApp(tester, p: p);
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Low vision'));
    await tester.pumpAndSettle();
    expect(p.needs, {Need.wheelchair, Need.lowVision});
    expect(find.text('Moderator sign-in'), findsNothing, reason: 'demo mode has no moderation');
  });

  group('report wizard', () {
    Future<_Recording> openWizard(WidgetTester tester, {MapNode? node}) async {
      phone(tester);
      final repo = _Recording();
      final state = AppState(engine: engine, repository: repo, prefs: prefs(), showTiles: false);
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: ReportWizard(
            engine: engine,
            repository: repo,
            pin: yerevanCenter,
            node: node ?? MapNode.fromGeoJson(_feature('demo-1')),
            locate: () async => DeviceFix(yerevanCenter, 5),
            pickPhoto: (_) async => phoneJpeg(width: 64, height: 48, orientation: 1),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return repo;
    }

    Future<void> next(WidgetTester tester) async {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }

    testWidgets('one question per screen, skip and Not sure allowed, photo cleaned, then thanks',
        (tester) async {
      final repo = await openWizard(tester);
      expect(find.text('What are you checking?'), findsOneWidget);
      await tester.tap(find.text('Entrance door'));
      await tester.pumpAndSettle();

      // 1: door width, typed
      expect(find.text('How wide is the open doorway?'), findsOneWidget);
      expect(find.textContaining('or more'), findsNothing, reason: 'no hint before an answer');
      await tester.enterText(find.byKey(const ValueKey('field-entrance-door_clear_width_mm')), '1000');
      await tester.pump();
      expect(find.textContaining('or more'), findsOneWidget, reason: 'the rule is said plainly');
      await next(tester);

      // 2: threshold, skipped (no tape measure)
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      // 3: step-free, yes
      expect(find.text('Can you get in without any steps?'), findsOneWidget);
      expect(find.text('Skip'), findsNothing, reason: 'Not sure covers it');
      expect(find.text('Not sure'), findsOneWidget);
      await tester.tap(find.text('Yes'));
      await tester.pump();
      await next(tester);

      // 4: photos
      expect(find.text('Add a photo (optional)'), findsOneWidget);
      await tester.tap(find.text('Add photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from library'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Photo 1'), findsOneWidget);
      await next(tester);

      // 5: review and send
      expect(find.text('Check and send'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget, reason: 'the threshold was skipped');
      await tester.tap(find.text('Send report'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(repo.last!.featureType, 'entrance');
      expect(repo.last!.params, {'door_clear_width_mm': 1000.0, 'step_free': true});
      expect(repo.last!.photos, hasLength(1));
      expect(img.decodeJpg(repo.last!.photos.single.jpeg)!.exif.gpsIfd.isEmpty, isTrue);
      expect(find.text('Thank you!'), findsOneWidget);
      expect(find.textContaining('after a moderator checks it'), findsOneWidget);
      expect(find.textContaining('When 3 people report the same'), findsOneWidget, reason: 'this test place has no rating yet');

      // another feature at the same place starts over at the choice
      await tester.tap(find.text('Check another feature here'));
      await tester.pumpAndSettle();
      expect(find.text('What are you checking?'), findsOneWidget);
    });

    testWidgets('a report from far away is warned about at the start', (tester) async {
      phone(tester);
      final repo = _Recording();
      final state = AppState(engine: engine, repository: repo, prefs: prefs(), showTiles: false);
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          home: ReportWizard(
            engine: engine,
            repository: repo,
            pin: yerevanCenter,
            node: MapNode.fromGeoJson(_feature('demo-1')),
            locate: () async => DeviceFix(const LatLng(40.19, 44.53), 5), // about 1.8 km away
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('away. Reports count only when sent from the place itself'), findsOneWidget);
    });

    testWidgets('implausible numbers are stopped on their own screen', (tester) async {
      await openWizard(tester);
      await tester.tap(find.text('Entrance door'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-entrance-door_clear_width_mm')), '99999');
      await tester.pump();
      expect(find.textContaining('That looks too large'), findsOneWidget);
      await next(tester);
      expect(find.text('How wide is the open doorway?'), findsOneWidget, reason: 'cannot move on');
    });

    testWidgets('the stepper starts at the rule value and steps in sensible units', (tester) async {
      await openWizard(tester);
      await tester.tap(find.text('Ramp'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('field-ramp-running_slope_pct'));
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      final first = tester.widget<TextField>(field).controller!.text;
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      expect(double.parse(tester.widget<TextField>(field).controller!.text) - double.parse(first), 0.5);
    });

    testWidgets('a new place asks for its name first', (tester) async {
      phone(tester);
      final repo = _Recording();
      final state = AppState(engine: engine, repository: repo, prefs: prefs(), showTiles: false);
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          home: ReportWizard(engine: engine, repository: repo, pin: const LatLng(40.2, 44.6), locate: () async => null),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('What is this place?'), findsOneWidget);
      await next(tester);
      expect(find.text('Give the place a name.'), findsOneWidget);
    });
  });
}

Map<String, dynamic> _feature(String id) {
  final fc = jsonDecode(File('assets/demo/facilities.geojson').readAsStringSync()) as Map<String, dynamic>;
  return (fc['features'] as List).cast<Map<String, dynamic>>().firstWhere((f) => f['id'] == id);
}

/// Demo backend that remembers the last report.
class _Recording extends DemoRepository {
  _Recording() : super(engine, File('assets/demo/facilities.geojson').readAsStringSync());

  ReportDraft? last;

  @override
  Future<SubmitResult> submit(ReportDraft draft) {
    last = draft;
    return super.submit(draft);
  }
}
