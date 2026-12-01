import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../data/location.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../ontology/ontology.dart';
import '../ontology/rating_engine.dart';
import 'band_style.dart';

/// Form generated from the ontology: one field per parameter of the chosen
/// feature type, with the compliance rule shown next to it and a live score.
class ReportFormScreen extends StatefulWidget {
  const ReportFormScreen({
    super.key,
    required this.engine,
    required this.repository,
    required this.pin,
    this.node,
    this.locate = currentFix,
  });

  final RatingEngine engine;
  final AccessRepository repository;
  final LatLng pin;

  /// Existing place, or null when reporting a new one at [pin].
  final MapNode? node;

  /// Injected so tests can run without GPS.
  final Future<DeviceFix?> Function() locate;

  @override
  State<ReportFormScreen> createState() => _ReportFormScreenState();
}

class _ReportFormScreenState extends State<ReportFormScreen> {
  late FeatureType _type = widget.engine.ontology.featureTypes.first;
  final _numbers = <String, TextEditingController>{};
  final _bools = <String, bool?>{};
  final _name = TextEditingController();
  String _category = 'clinic';
  bool _submitting = false;

  Ontology get _ontology => widget.engine.ontology;

  @override
  void dispose() {
    for (final c in _numbers.values) {
      c.dispose();
    }
    _name.dispose();
    super.dispose();
  }

  TextEditingController _controller(String key) =>
      _numbers.putIfAbsent(key, TextEditingController.new);

  Map<String, Object?> _rawParams() {
    final raw = <String, Object?>{};
    for (final p in _type.parameters) {
      if (p.type == ParamType.boolean) {
        raw[p.key] = _bools[p.key];
      } else {
        final text = _controller(p.key).text.trim().replaceAll(',', '.');
        raw[p.key] = text.isEmpty ? null : (double.tryParse(text) ?? double.nan);
      }
    }
    return raw;
  }

  /// Returns the evaluation, or the validation message as a String.
  Object _preview() {
    try {
      final clean = widget.engine.sanitize(_type.key, _rawParams());
      return widget.engine.evaluate(_type.key, clean);
    } on InvalidReport catch (e) {
      return e.message;
    }
  }

  void _switchType(FeatureType t) => setState(() {
        _type = t;
        for (final c in _numbers.values) {
          c.clear();
        }
        _bools.clear();
      });

  Future<void> _submit() async {
    final preview = _preview();
    if (preview is String) {
      _snack(preview);
      return;
    }
    setState(() => _submitting = true);
    try {
      final fix = await widget.locate();
      final draft = ReportDraft(
        featureType: _type.key,
        params: widget.engine.sanitize(_type.key, _rawParams()),
        pin: widget.node?.position ?? widget.pin,
        nodeId: widget.node?.id,
        newPlaceName: widget.node == null ? _name.text : null,
        newPlaceCategory: _category,
        deviceLocation: fix?.position,
        accuracyMeters: fix?.accuracyMeters,
      );
      final result = await widget.repository.submit(draft);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(result.status == 'accepted' ? 'Report saved' : 'Report flagged'),
          content: Text(result.explanation),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } on RepositoryException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Could not send the report. Check your connection.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final preview = _preview();
    return Scaffold(
      appBar: AppBar(title: Text(widget.node?.name ?? 'New place')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          if (widget.node == null) ...[
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Place name', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Type of place', border: OutlineInputBorder()),
              items: [
                for (final e in facilityCategories.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _category = v ?? 'other'),
            ),
            const SizedBox(height: 20),
          ],
          Text('What are you checking?', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in _ontology.featureTypes)
                ChoiceChip(
                  label: Text(t.label),
                  selected: t.key == _type.key,
                  onSelected: (_) => _switchType(t),
                ),
            ],
          ),
          const SizedBox(height: 16),
          for (final p in _type.parameters) _field(p),
          const SizedBox(height: 8),
          _PreviewCard(preview: preview, ontology: _ontology),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _submitting ? null : _submit,
            icon: _submitting
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send),
            label: const Text('Send report'),
          ),
        ),
      ),
    );
  }

  Widget _field(Parameter p) {
    final hint = _ruleText(p);
    if (p.type == ParamType.boolean) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.label),
            if (hint != null) Text(hint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 6),
            SegmentedButton<bool?>(
              segments: const [
                ButtonSegment(value: true, label: Text('Yes')),
                ButtonSegment(value: false, label: Text('No')),
                ButtonSegment(value: null, label: Text('Not sure')),
              ],
              selected: {_bools[p.key]},
              onSelectionChanged: (s) => setState(() => _bools[p.key] = s.first),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        key: ValueKey('field-${_type.key}-${p.key}'),
        controller: _controller(p.key),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: p.label,
          suffixText: p.unit,
          helperText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  String? _ruleText(Parameter p) {
    final r = p.rule;
    if (r == null) return null;
    String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    final req = switch (r.op) {
      RuleOp.max => 'Required: at most ${n(r.value!)} ${p.unit ?? ''}',
      RuleOp.min => 'Required: at least ${n(r.value!)} ${p.unit ?? ''}',
      RuleOp.isTrue => 'Required: yes',
    };
    return '${req.trim()} · ${r.source}';
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview, required this.ontology});

  final Object preview;
  final Ontology ontology;

  @override
  Widget build(BuildContext context) {
    if (preview is String) {
      return Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: ListTile(leading: const Icon(Icons.error_outline), title: Text(preview as String)),
      );
    }
    final e = preview as FeatureEvaluation;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Preview', style: Theme.of(context).textTheme.titleSmall),
                RatingBadge(rating: e.score, band: ontology.bandFor(e.score)?.id),
              ],
            ),
            if (e.checks.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Fill in what you can measure or see.'),
              ),
            for (final c in e.checks)
              Row(
                children: [
                  Icon(c.passed ? Icons.check_circle : Icons.cancel,
                      size: 18, color: c.passed ? const Color(0xFF1B7F3B) : const Color(0xFFC62828)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(c.parameter.label)),
                  Text(c.passed ? 'meets rule' : 'fails rule'),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
