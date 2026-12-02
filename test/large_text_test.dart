import 'package:access_map/ui/app_state.dart';
import 'package:access_map/ui/map_screen.dart';
import 'package:access_map/ui/report_wizard.dart';
import 'package:access_map/ui/theme.dart';
import 'package:access_map/main.dart';
import 'package:access_map/data/location.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show engine, demoRepo, prefs, phone;

/// Every screen at 200% text (the largest common accessibility setting).
/// Any RenderFlex overflow fails the test.
void main() {
  Widget big(Widget child) => MediaQuery(
        data: const MediaQueryData(size: Size(393, 852), textScaler: TextScaler.linear(2)),
        child: child,
      );

  testWidgets('map, place card, nearby and me fit at 200% text', (tester) async {
    phone(tester, height: 852);
    await tester.pumpWidget(big(AccessMapApp(engine: engine, repository: demoRepo(), showTiles: false, prefs: prefs())));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Demo Central Hospital, Accessible, \d+ of 100$')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -2000));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.list_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();
  });

  testWidgets('onboarding fits at 200% text', (tester) async {
    phone(tester, height: 852);
    await tester.pumpWidget(big(AccessMapApp(
        engine: engine, repository: demoRepo(), showTiles: false, prefs: prefs(introSeen: false))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  });

  testWidgets('every wizard step fits at 200% text', (tester) async {
    phone(tester, height: 852);
    final repo = demoRepo();
    await tester.pumpWidget(big(AppScope(
      state: AppState(engine: engine, repository: repo, prefs: prefs(), showTiles: false),
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ReportWizard(
          engine: engine,
          repository: repo,
          pin: yerevanCenter,
          locate: () async => DeviceFix(yerevanCenter, 5),
        ),
      ),
    )));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Polyclinic No. 8');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Ramp'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Ramp'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 7; i++) {
      final next = find.text('Next');
      if (next.evaluate().isEmpty) break;
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    expect(find.text('Check and send'), findsOneWidget);
  });
}
