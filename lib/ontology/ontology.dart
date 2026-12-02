import 'dart:convert';

/// Typed view of `ontology/accessibility.jsonld`.
///
/// The JSON-LD file is the single source of truth for feature types,
/// parameters and compliance rules. The app reads it for forms and instant
/// rating previews; `tool/gen_rules_sql.dart` turns it into the SQL seed the
/// database uses for authoritative scoring.
class Ontology {
  Ontology({
    required this.version,
    required this.criticalCap,
    required this.bands,
    required this.featureTypes,
  });

  final String version;
  final int criticalCap;
  final List<RatingBand> bands;
  final List<FeatureType> featureTypes;

  factory Ontology.parse(String source) =>
      Ontology.fromJson(jsonDecode(source) as Map<String, dynamic>);

  factory Ontology.fromJson(Map<String, dynamic> json) {
    final scoring = json['scoring'] as Map<String, dynamic>;
    final bands = (scoring['bands'] as List)
        .map((b) => RatingBand.fromJson(b as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => b.minScore.compareTo(a.minScore));
    return Ontology(
      version: json['version'] as String,
      criticalCap: scoring['criticalCap'] as int,
      bands: bands,
      featureTypes: (json['featureTypes'] as List)
          .map((f) => FeatureType.fromJson(f as Map<String, dynamic>))
          .toList(),
    );
  }

  FeatureType featureType(String key) => featureTypes.firstWhere(
        (f) => f.key == key,
        orElse: () => throw ArgumentError('Unknown feature type: $key'),
      );

  /// Band for a score; null score means "not rated yet".
  RatingBand? bandFor(int? score) {
    if (score == null) return null;
    return bands.firstWhere((b) => score >= b.minScore);
  }
}

class RatingBand {
  RatingBand({required this.id, required this.label, required this.minScore});

  final String id;
  final String label;
  final int minScore;

  factory RatingBand.fromJson(Map<String, dynamic> json) => RatingBand(
        id: json['id'] as String,
        label: json['label'] as String,
        minScore: json['minScore'] as int,
      );
}

class FeatureType {
  FeatureType({
    required this.iri,
    required this.key,
    required this.label,
    required this.parameters,
  });

  final String iri;
  final String key;
  final String label;
  final List<Parameter> parameters;

  factory FeatureType.fromJson(Map<String, dynamic> json) => FeatureType(
        iri: json['@id'] as String,
        key: json['key'] as String,
        label: json['label'] as String,
        parameters: (json['parameters'] as List)
            .map((p) => Parameter.fromJson(p as Map<String, dynamic>))
            .toList(),
      );
}

enum ParamType { number, boolean }

class Parameter {
  Parameter({
    required this.iri,
    required this.key,
    required this.label,
    required this.type,
    this.unit,
    this.plausibleMin,
    this.plausibleMax,
    this.rule,
    this.question,
  });

  final String iri;
  final String key;
  final String label;

  /// Plain wording for volunteers ("How wide is the open doorway?").
  final String? question;
  final ParamType type;
  final String? unit;
  final double? plausibleMin;
  final double? plausibleMax;
  final Rule? rule;

  factory Parameter.fromJson(Map<String, dynamic> json) {
    final plausible = json['plausible'] as List?;
    final rule = json['rule'] as Map<String, dynamic>?;
    return Parameter(
      iri: json['@id'] as String,
      key: json['key'] as String,
      label: json['label'] as String,
      type: ParamType.values.byName(json['datatype'] as String),
      unit: json['unit'] as String?,
      plausibleMin: (plausible?[0] as num?)?.toDouble(),
      plausibleMax: (plausible?[1] as num?)?.toDouble(),
      rule: rule == null ? null : Rule.fromJson(rule),
      question: json['question'] as String?,
    );
  }
}

enum RuleOp { max, min, isTrue }

enum Severity { critical, major, minor }

class Rule {
  Rule({
    required this.op,
    required this.severity,
    required this.weight,
    required this.source,
    this.value,
  });

  final RuleOp op;
  final double? value;
  final Severity severity;
  final int weight;
  final String source;

  factory Rule.fromJson(Map<String, dynamic> json) => Rule(
        op: switch (json['op'] as String) {
          'max' => RuleOp.max,
          'min' => RuleOp.min,
          'is_true' => RuleOp.isTrue,
          final other => throw FormatException('Unknown rule op: $other'),
        },
        value: (json['value'] as num?)?.toDouble(),
        severity: Severity.values.byName(json['severity'] as String),
        weight: json['weight'] as int,
        source: json['source'] as String,
      );

  String get opSql => switch (op) {
        RuleOp.max => 'max',
        RuleOp.min => 'min',
        RuleOp.isTrue => 'is_true',
      };
}
