import 'dart:io';

import 'package:access_map/data/demo_repository.dart';
import 'package:access_map/main.dart';
import 'package:access_map/ontology/ontology.dart';
import 'package:access_map/ontology/rating_engine.dart';
import 'package:access_map/ui/map_screen.dart';
import 'package:access_map/ui/report_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final engine = RatingEngine(Ontology.parse(File('ontology/accessibility.jsonld').readAsStringSync()));
  DemoRepository repo() => DemoRepository(engine, File('assets/demo/facilities.geojson').readAsStringSync());

  testWidgets('map shows demo places with accessible labels', (tester) async {
    await tester.pumpWidget(AccessMapApp(engine: engine, repository: repo(), showTiles: false));
    await tester.pumpAndSettle();

    expect(find.text('Demo data'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Demo Central Hospital, Accessible, 100 of 100')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Demo Pharmacy Arabkir, Not accessible')), findsOneWidget);
  });

  testWidgets('tapping a place opens its rule checks', (tester) async {
    await tester.pumpWidget(AccessMapApp(engine: engine, repository: repo(), showTiles: false));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel(RegExp('Demo Polyclinic No. 3')));
    await tester.pumpAndSettle();

    expect(find.text('Demo Polyclinic No. 3'), findsOneWidget);
    expect(find.text('Ramp'), findsOneWidget);
    expect(find.text('9.5 %'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Report accessibility here'), 200,
        scrollable: find.byType(Scrollable).last);
    expect(find.text('Report accessibility here'), findsOneWidget);
  });

  testWidgets('report form previews the score and blocks implausible values', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ReportFormScreen(
        engine: engine,
        repository: repo(),
        pin: yerevanCenter,
        locate: () async => null,
      ),
    ));
    // phone-sized screen so the preview card below the fields is built
    tester.view.physicalSize = const Size(1170, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pump();

    // first feature type in the ontology is Ramp
    final slope = find.byKey(const ValueKey('field-ramp-running_slope_pct'));
    await tester.enterText(slope, '6');
    await tester.pump();
    expect(find.text('100 · Accessible'), findsOneWidget);

    await tester.enterText(slope, '12');
    await tester.pump();
    // the only evaluated rule is critical and fails
    expect(find.text('0 · Not accessible'), findsOneWidget);

    await tester.enterText(slope, '80');
    await tester.pump();
    expect(find.textContaining('plausible range'), findsOneWidget);
  });
}
