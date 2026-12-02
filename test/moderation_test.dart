import 'dart:io';

import 'package:access_map/data/demo_repository.dart';
import 'package:access_map/data/moderation.dart';
import 'package:access_map/data/needs.dart';
import 'package:access_map/data/repository.dart';
import 'package:access_map/main.dart';
import 'package:access_map/ontology/ontology.dart';
import 'package:access_map/ontology/rating_engine.dart';
import 'package:access_map/ui/moderator_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> queueJson() => {
      'photos': [
        {
          'report_id': 'r1',
          'node_name': 'Polyclinic 3',
          'feature_type': 'entrance',
          'params': {'door_clear_width_mm': 1000, 'step_free': true},
          'photos': ['a.jpg'],
          'created_at': '2026-12-02T10:00:00Z',
        },
      ],
      'flagged': [
        {
          'report_id': 'r2',
          'node_name': 'Pharmacy',
          'feature_type': 'ramp',
          'params': {'running_slope_pct': 7},
          'photos': <String>[],
          'flag_reason': 'too_far',
          'distance_m': 420.4,
          'created_at': '2026-12-02T11:00:00Z',
        },
      ],
      'disputed': [
        {
          'node_name': 'Clinic X',
          'reporters': 3,
          'issues': {
            'entrance': [
              {'param': 'threshold_height_mm', 'reason': 'values disagree', 'cv': 0.31},
            ],
          },
        },
      ],
    };

class FakeModeration implements ModerationApi {
  bool moderator = false;
  final calls = <String>[];

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    if (password != 'right') throw RepositoryException('Invalid login credentials');
    moderator = true;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    moderator = false;
  }

  @override
  Future<bool> isModerator() async => moderator;

  @override
  Future<ModerationQueue> queue() async => ModerationQueue.fromJson(queueJson());

  @override
  Future<void> reviewPhotos(QueueReport r, String decision, {String? note}) async =>
      calls.add('photos ${r.reportId}@${r.seenAt} $decision ${note ?? '-'}');

  @override
  Future<void> reviewReport(QueueReport r, String decision, {String? note}) async =>
      calls.add('report ${r.reportId}@${r.seenAt} $decision ${note ?? '-'}');

  @override
  Future<List<String>> photoUrls(List<String> names) async =>
      [for (final n in names) 'https://example.invalid/$n'];
}

void main() {
  final engine = RatingEngine(Ontology.parse(File('ontology/accessibility.jsonld').readAsStringSync()));

  test('queue JSON is parsed, disagreements become readable lines', () {
    final q = ModerationQueue.fromJson(queueJson());
    expect(q.photos.single.photos, ['a.jpg']);
    expect(q.flagged.single.flagReason, 'too_far');
    expect(q.disputed.single.issues, ['entrance · threshold_height_mm: values disagree']);
  });

  testWidgets('moderator sign-in is in Me, only in live mode', (tester) async {
    tester.view.physicalSize = const Size(393 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = DemoRepository(engine, File('assets/demo/facilities.geojson').readAsStringSync());
    final p = Preferences(null)..introSeen = true;
    await tester.pumpWidget(AccessMapApp(engine: engine, repository: repo, showTiles: false, prefs: p));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    expect(find.text('Moderator sign-in'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(AccessMapApp(
        engine: engine, repository: repo, showTiles: false, prefs: p, moderation: FakeModeration()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Moderator sign-in'), 200);
    expect(find.text('Moderator sign-in'), findsOneWidget);
  });

  testWidgets('wrong password shows the error, right one opens the queue', (tester) async {
    final api = FakeModeration();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () => openModeration(c, api, engine.ontology),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Moderator sign-in'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'mod@example.org');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'wrong');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid login credentials'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'right');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Review queue'), findsOneWidget);
    expect(find.text('Photos (1)'), findsOneWidget);
  });

  testWidgets('approving photos removes them from the queue', (tester) async {
    final api = FakeModeration()..moderator = true;
    await tester.pumpWidget(MaterialApp(home: ModeratorScreen(api: api, ontology: engine.ontology)));
    await tester.pumpAndSettle();

    expect(find.text('Polyclinic 3'), findsOneWidget);
    expect(find.text('Door clear width: 1000 mm'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('photos r1@2026-12-02T10:00:00Z approved -'),
        reason: 'the decision names the version the moderator saw');
    expect(find.text('Photos (0)'), findsOneWidget);
    expect(find.text('No photos waiting for review.'), findsOneWidget);
  });

  testWidgets('rejecting a flagged report needs a reason', (tester) async {
    final api = FakeModeration()..moderator = true;
    await tester.pumpWidget(MaterialApp(home: ModeratorScreen(api: api, ontology: engine.ontology)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flagged (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Sent from far away · 420 m from the place'), findsOneWidget);

    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull, reason: 'no reason yet');

    await tester.enterText(find.byType(TextField), 'measured the wrong building');
    await tester.pump();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(api.calls, contains('report r2@2026-12-02T11:00:00Z rejected measured the wrong building'));
    expect(find.text('Flagged (0)'), findsOneWidget);
  });

  testWidgets("a moderator's own report has no decision buttons", (tester) async {
    final api = _OwnQueue()..moderator = true;
    await tester.pumpWidget(MaterialApp(home: ModeratorScreen(api: api, ontology: engine.ontology)));
    await tester.pumpAndSettle();
    expect(find.text('Your own report. Another moderator must review it.'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
  });

  testWidgets('disagreements tab explains why a place is not rated', (tester) async {
    final api = FakeModeration()..moderator = true;
    await tester.pumpWidget(MaterialApp(home: ModeratorScreen(api: api, ontology: engine.ontology)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disagreements (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Clinic X'), findsOneWidget);
    expect(find.textContaining('threshold_height_mm: values disagree'), findsOneWidget);
  });

  testWidgets('sign out ends the moderator session', (tester) async {
    final api = FakeModeration()..moderator = true;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () => openModeration(c, api, engine.ontology),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(api.moderator, isFalse);
    expect(find.text('open'), findsOneWidget);
  });
}

class _OwnQueue extends FakeModeration {
  @override
  Future<ModerationQueue> queue() async {
    final j = queueJson();
    (j['photos'] as List).first['own'] = true;
    return ModerationQueue.fromJson(j);
  }
}
