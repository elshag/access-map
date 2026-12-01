import 'ontology.dart';

/// Result of checking one parameter value against its rule.
class RuleCheck {
  RuleCheck(this.parameter, this.value, this.passed);

  final Parameter parameter;
  final Object value;
  final bool passed;
}

class FeatureEvaluation {
  FeatureEvaluation({
    required this.featureType,
    required this.score,
    required this.checks,
    required this.criticalFailed,
  });

  final FeatureType featureType;

  /// 0–100, or null when no parameter with a rule was filled in.
  final int? score;
  final List<RuleCheck> checks;
  final bool criticalFailed;
}

/// Raised when a report breaks the ontology's schema (sanitization step).
class InvalidReport implements Exception {
  InvalidReport(this.message);
  final String message;
  @override
  String toString() => 'InvalidReport: $message';
}

/// Pure Dart mirror of the SQL `am_score_feature` function. Both are tested
/// against the same fixtures in `test/fixtures/scoring_cases.json`.
class RatingEngine {
  RatingEngine(this.ontology);

  final Ontology ontology;

  /// Validates types, unknown keys and plausible ranges. Returns the cleaned
  /// parameters (nulls dropped, ints widened to doubles).
  Map<String, Object> sanitize(String featureKey, Map<String, Object?> raw) {
    final type = ontology.featureType(featureKey);
    final known = {for (final p in type.parameters) p.key: p};
    final clean = <String, Object>{};
    for (final entry in raw.entries) {
      final param = known[entry.key];
      if (param == null) {
        throw InvalidReport('Unknown parameter "${entry.key}" for $featureKey');
      }
      final v = entry.value;
      if (v == null) continue;
      switch (param.type) {
        case ParamType.boolean:
          if (v is! bool) throw InvalidReport('${param.key} must be yes/no');
          clean[param.key] = v;
        case ParamType.number:
          if (v is! num || v.isNaN || v.isInfinite) {
            throw InvalidReport('${param.key} must be a number');
          }
          final d = v.toDouble();
          if ((param.plausibleMin != null && d < param.plausibleMin!) ||
              (param.plausibleMax != null && d > param.plausibleMax!)) {
            throw InvalidReport(
              '${param.label} ${_fmt(d)} ${param.unit ?? ''} is outside the '
                      'plausible range ${_fmt(param.plausibleMin!)}–'
                      '${_fmt(param.plausibleMax!)}'
                  .trim(),
            );
          }
          clean[param.key] = d;
      }
    }
    return clean;
  }

  FeatureEvaluation evaluate(String featureKey, Map<String, Object> params) {
    final type = ontology.featureType(featureKey);
    final checks = <RuleCheck>[];
    var earned = 0;
    var total = 0;
    var criticalFailed = false;
    for (final p in type.parameters) {
      final rule = p.rule;
      final v = params[p.key];
      if (rule == null || v == null) continue;
      final passed = switch (rule.op) {
        RuleOp.max => (v as num) <= rule.value!,
        RuleOp.min => (v as num) >= rule.value!,
        RuleOp.isTrue => v == true,
      };
      checks.add(RuleCheck(p, v, passed));
      total += rule.weight;
      if (passed) {
        earned += rule.weight;
      } else if (rule.severity == Severity.critical) {
        criticalFailed = true;
      }
    }
    int? score;
    if (total > 0) {
      score = (100 * earned / total).round();
      if (criticalFailed && score > ontology.criticalCap) {
        score = ontology.criticalCap;
      }
    }
    return FeatureEvaluation(
      featureType: type,
      score: score,
      checks: checks,
      criticalFailed: criticalFailed,
    );
  }

  /// Facility rating: rounded mean of the non-null feature scores.
  int? facilityRating(Iterable<int?> featureScores) {
    final s = featureScores.whereType<int>().toList();
    if (s.isEmpty) return null;
    return (s.reduce((a, b) => a + b) / s.length).round();
  }

  static String _fmt(double d) =>
      d == d.roundToDouble() ? d.toInt().toString() : d.toString();
}
