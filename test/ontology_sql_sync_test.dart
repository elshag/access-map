import 'dart:io';

import 'package:access_map/ontology/ontology.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/gen_rules_sql.dart' as gen;

void main() {
  test('SQL seed is generated from the current ontology', () {
    final ontology = Ontology.parse(File(gen.ontologyPath).readAsStringSync());
    expect(
      File(gen.outputPath).readAsStringSync(),
      gen.generateSeedSql(ontology),
      reason: 'Run: dart run tool/gen_rules_sql.dart',
    );
  });
}
