import 'dart:convert';
import 'dart:io';

import 'package:access_map/ontology/ontology.dart';
import 'package:access_map/ontology/rating_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final ontology = Ontology.parse(File('ontology/accessibility.jsonld').readAsStringSync());
  final engine = RatingEngine(ontology);

  group('shared scoring fixtures (same cases as tool/sql_scoring_check.dart)', () {
    final cases = (jsonDecode(File('test/fixtures/scoring_cases.json').readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();
    for (final c in cases) {
      test(c['name'] as String, () {
        final clean = engine.sanitize(
          c['feature'] as String,
          (c['params'] as Map<String, dynamic>).cast<String, Object?>(),
        );
        expect(engine.evaluate(c['feature'] as String, clean).score, c['expected']);
      });
    }
  });

  group('sanitize', () {
    test('rejects unknown parameters', () {
      expect(() => engine.sanitize('ramp', {'colour': 'red'}), throwsA(isA<InvalidReport>()));
    });
    test('rejects implausible values', () {
      expect(
        () => engine.sanitize('ramp', {'running_slope_pct': 80}),
        throwsA(isA<InvalidReport>().having((e) => e.message, 'message', contains('plausible range'))),
      );
    });
    test('rejects wrong types', () {
      expect(() => engine.sanitize('tactile_paving', {'present': 1}), throwsA(isA<InvalidReport>()));
      expect(() => engine.sanitize('ramp', {'rise_mm': double.nan}), throwsA(isA<InvalidReport>()));
    });
    test('drops empty values', () {
      expect(engine.sanitize('ramp', {'rise_mm': null, 'has_handrails': true}), {'has_handrails': true});
    });
    test('rejects unknown feature types', () {
      expect(() => engine.sanitize('lift', {}), throwsArgumentError);
    });
  });

  group('ratings', () {
    test('bands follow the ontology thresholds', () {
      expect(ontology.bandFor(100)!.id, 'accessible');
      expect(ontology.bandFor(85)!.id, 'accessible');
      expect(ontology.bandFor(84)!.id, 'partial');
      expect(ontology.bandFor(50)!.id, 'partial');
      expect(ontology.bandFor(49)!.id, 'inaccessible');
      expect(ontology.bandFor(null), isNull);
    });
    test('facility rating is the rounded mean of feature scores', () {
      expect(engine.facilityRating([100, 49, null]), 75);
      expect(engine.facilityRating([null]), isNull);
    });
    test('every rule names its normative source', () {
      for (final f in ontology.featureTypes) {
        for (final p in f.parameters) {
          expect(p.rule?.source, isNotEmpty, reason: '${f.key}.${p.key}');
          if (p.type == ParamType.number) {
            expect(p.plausibleMin, isNotNull, reason: '${f.key}.${p.key}');
          }
        }
      }
    });
  });
}
