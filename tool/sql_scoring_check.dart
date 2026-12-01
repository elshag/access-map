// Checks that the SQL scoring (am_score_feature) gives the same results as
// the Dart RatingEngine for every case in test/fixtures/scoring_cases.json.
//
// Needs psql and a database where migrations 000001 and 000002 are applied:
//   DATABASE_URL=postgres://postgres@localhost:55432/postgres \
//     dart run tool/sql_scoring_check.dart
import 'dart:convert';
import 'dart:io';

void main() {
  final url = Platform.environment['DATABASE_URL'];
  if (url == null) {
    stderr.writeln('Set DATABASE_URL');
    exit(2);
  }
  final cases = jsonDecode(
    File('test/fixtures/scoring_cases.json').readAsStringSync(),
  ) as List;

  var failures = 0;
  for (final c in cases.cast<Map<String, dynamic>>()) {
    final params = jsonEncode(c['params']).replaceAll("'", "''");
    final sql = "select coalesce(am_score_feature('${c['feature']}', "
        "'$params'::jsonb)::text, 'null');";
    final r = Process.runSync('psql', [url, '-tAqc', sql]);
    final got = (r.stdout as String).trim();
    final want = '${c['expected']}';
    final ok = r.exitCode == 0 && got == want;
    if (!ok) failures++;
    stdout.writeln('${ok ? 'PASS' : 'FAIL'}  ${c['name']}: got $got, want $want'
        '${r.exitCode == 0 ? '' : ' (${(r.stderr as String).trim()})'}');
  }

  // Sanitization must reject an implausible value.
  final bad = Process.runSync('psql', [
    url,
    '-tAqc',
    "select am_sanitize('ramp', '{\"running_slope_pct\": 80}'::jsonb);",
  ]);
  final rejected = bad.exitCode != 0 &&
      (bad.stderr as String).contains('outside the plausible range');
  if (!rejected) failures++;
  stdout.writeln('${rejected ? 'PASS' : 'FAIL'}  sanitize rejects slope 80%');

  stdout.writeln('${cases.length + 1 - failures}/${cases.length + 1} passed');
  exit(failures == 0 ? 0 : 1);
}
