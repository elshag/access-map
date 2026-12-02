import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../data/location.dart';
import '../data/models.dart';
import '../data/needs.dart';
import '../data/photos.dart';
import '../data/repository.dart';
import '../ontology/ontology.dart';
import '../ontology/rating_engine.dart';
import 'photo_picker_field.dart';
import 'status.dart';
import 'theme.dart';

IconData featureIcon(String key) => switch (key) {
      'ramp' => Icons.accessible_forward_rounded,
      'entrance' => Icons.door_front_door_rounded,
      'tactile_paving' => Icons.blind_rounded,
      'sidewalk' => Icons.directions_walk_rounded,
      'toilet' => Icons.wc_rounded,
      'parking' => Icons.local_parking_rounded,
      _ => Icons.checklist_rounded,
    };

/// Reporting, one question per screen: (new place) → what you check → one
/// screen per measurement → photos → review and send. "Not sure" is always
/// allowed; measuring is optional.
class ReportWizard extends StatefulWidget {
  const ReportWizard({
    super.key,
    required this.engine,
    required this.repository,
    required this.pin,
    this.node,
    this.locate = currentFix,
    this.pickPhoto = pickWithImagePicker,
  });

  final RatingEngine engine;
  final AccessRepository repository;
  final LatLng pin;

  /// Existing place, or null for a new one at [pin].
  final MapNode? node;
  final Future<DeviceFix?> Function() locate;
  final PickPhoto pickPhoto;

  @override
  State<ReportWizard> createState() => _ReportWizardState();
}

sealed class _Step {}

class _PlaceStep extends _Step {}

class _FeatureStep extends _Step {}

class _ParamStep extends _Step {
  _ParamStep(this.param);
  final Parameter param;
}

class _PhotoStep extends _Step {}

class _ReviewStep extends _Step {}

class _ReportWizardState extends State<ReportWizard> {
  late FeatureType _type = widget.engine.ontology.featureTypes.first;
  bool _typeChosen = false;
  final _numbers = <String, TextEditingController>{};
  final _bools = <String, bool?>{};
  final _name = TextEditingController();
  String _category = 'clinic';
  List<ReportPhoto> _photos = const [];
  int _index = 0;
  bool _sending = false;

  /// Location read when the wizard opens, so a too-far warning comes first,
  /// not after the work is done. Read again at send time.
  DeviceFix? _fix;
  bool _located = false;
  static const _maxDistanceMeters = 150.0;

  @override
  void initState() {
    super.initState();
    widget.locate().then((f) {
      if (mounted) {
        setState(() {
          _fix = f;
          _located = true;
        });
      }
    }).catchError((_) {
      if (mounted) setState(() => _located = true);
    });
  }

  /// Metres between the person and the place, when known.
  double? get _distanceAway {
    final f = _fix;
    if (f == null) return null;
    return const Distance()(f.position, widget.node?.position ?? widget.pin);
  }

  Widget? _distanceWarning() {
    if (!_located) return null;
    final d = _distanceAway;
    final c = context.colors;
    final text = d == null
        ? 'We could not get your location. Reports count only when sent from the place itself.'
        : d > _maxDistanceMeters
            ? 'You are about ${d >= 1000 ? '${(d / 1000).toStringAsFixed(1)} km' : '${d.round()} m'} away. '
                'Reports count only when sent from the place itself.'
            : null;
    if (text == null) return null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.partSoft, borderRadius: BorderRadius.circular(Radii.card)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.location_off_rounded, color: c.partInk),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: c.ink, fontSize: 15))),
        ],
      ),
    );
  }

  Ontology get _ontology => widget.engine.ontology;

  List<_Step> get _steps => [
        if (widget.node == null) _PlaceStep(),
        _FeatureStep(),
        if (_typeChosen) ...[for (final p in _type.parameters) _ParamStep(p)],
        if (_typeChosen) ...[_PhotoStep(), _ReviewStep()],
      ];

  /// Steps shown in the progress label before the feature is chosen.
  int get _total => _typeChosen ? _steps.length : _steps.length + _type.parameters.length + 2;

  @override
  void dispose() {
    for (final c in _numbers.values) {
      c.dispose();
    }
    _name.dispose();
    super.dispose();
  }

  TextEditingController _controller(String key) => _numbers.putIfAbsent(key, TextEditingController.new);

  Map<String, Object?> _raw() => {
        for (final p in _type.parameters)
          p.key: p.type == ParamType.boolean
              ? _bools[p.key]
              : switch (_controller(p.key).text.trim().replaceAll(',', '.')) {
                  '' => null,
                  final t => double.tryParse(t) ?? double.nan,
                },
      };

  /// Evaluation, or the validation message.
  Object _preview() {
    try {
      return widget.engine.evaluate(_type.key, widget.engine.sanitize(_type.key, _raw()));
    } on InvalidReport catch (e) {
      return e.message;
    }
  }

  /// Blocks Next with a reason, or null when the step is fine.
  String? _problem(_Step step) => switch (step) {
        _PlaceStep() when _name.text.trim().length < 2 => 'Give the place a name.',
        _ParamStep(:final param) when param.type == ParamType.number => _numberProblem(param),
        _ReviewStep() when _preview() is String => _preview() as String,
        _ReviewStep() when (_preview() as FeatureEvaluation).checks.isEmpty =>
          'Answer at least one question, or go back and pick another feature.',
        _ => null,
      };

  String? _numberProblem(Parameter p) {
    final t = _controller(p.key).text.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    if (v == null || v.isNaN || v.isInfinite) return 'Enter a number.';
    if ((p.plausibleMin != null && v < p.plausibleMin!) || (p.plausibleMax != null && v > p.plausibleMax!)) {
      return 'That looks too ${p.plausibleMax != null && v > p.plausibleMax! ? 'large' : 'small'}. '
          'Expected ${_num(p.plausibleMin)}–${_num(p.plausibleMax)} ${p.unit ?? ''}.';
    }
    return null;
  }

  void _go(int delta) {
    final steps = _steps;
    if (delta > 0) {
      final problem = _problem(steps[_index]);
      if (problem != null) {
        _snack(problem);
        return;
      }
    }
    final next = _index + delta;
    if (next < 0) {
      Navigator.pop(context);
      return;
    }
    if (next >= steps.length) return;
    setState(() => _index = next);
  }

  void _chooseType(FeatureType t) {
    setState(() {
      if (t.key != _type.key) {
        for (final c in _numbers.values) {
          c.clear();
        }
        _bools.clear();
      }
      _type = t;
      _typeChosen = true;
    });
    _go(1);
  }

  Future<void> _send() async {
    final problem = _problem(_ReviewStep());
    if (problem != null) {
      _snack(problem);
      return;
    }
    setState(() => _sending = true);
    try {
      final fix = await widget.locate() ?? _fix;
      final result = await widget.repository.submit(ReportDraft(
        featureType: _type.key,
        params: widget.engine.sanitize(_type.key, _raw()),
        pin: widget.node?.position ?? widget.pin,
        nodeId: widget.node?.id,
        newPlaceName: widget.node == null ? _name.text.trim() : null,
        newPlaceCategory: _category,
        deviceLocation: fix?.position,
        accuracyMeters: fix?.accuracyMeters,
        photos: _photos,
      ));
      if (!mounted) return;
      HapticFeedback.lightImpact();
      final again = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ThanksScreen(
            result: result,
            placeName: widget.node?.name ?? _name.text.trim(),
            alreadyRated: widget.node != null && !widget.node!.isPending && widget.node!.rating != null,
          ),
        ),
      );
      if (!mounted) return;
      if (again == true) {
        // same place, next feature: back to the choice, answers cleared
        setState(() {
          _typeChosen = false;
          _photos = const [];
          for (final c in _numbers.values) {
            c.clear();
          }
          _bools.clear();
          _index = _steps.indexWhere((s) => s is _FeatureStep);
        });
        return;
      }
      Navigator.pop(context, true);
    } on RepositoryException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('Could not send the report. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _snack(String m) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final step = steps[_index.clamp(0, steps.length - 1)];
    final c = context.colors;
    final isLast = step is _ReviewStep;
    // yes/no steps have "Not sure"; the photo step is optional anyway
    final canSkip = step is _ParamStep && step.param.type == ParamType.number;
    final still = MediaQuery.of(context).disableAnimations;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(-1);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: _index == 0 ? 'Close' : 'Back',
            icon: Icon(_index == 0 ? Icons.close_rounded : Icons.arrow_back_rounded),
            onPressed: () => _go(-1),
          ),
          titleSpacing: 0,
          title: Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: (_index + 1) / _total),
                    duration: still ? Duration.zero : const Duration(milliseconds: 300),
                    builder: (_, v, _) => LinearProgressIndicator(
                      value: v,
                      minHeight: 8,
                      backgroundColor: c.line,
                      semanticsLabel: 'Step ${_index + 1} of $_total',
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              if (_typeChosen)
                Text('${_index + 1} of $_total', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(width: 16),
            ],
          ),
        ),
        body: AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 220),
          child: KeyedSubtree(key: ValueKey(_index), child: _stepBody(step)),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: step is _FeatureStep
              ? const SizedBox.shrink()
              : Row(
                  children: [
                    if (canSkip) ...[
                      Expanded(
                        flex: 2,
                        child: TextButton(
                          onPressed: () {
                            _controller(step.param.key).clear();
                            _go(1);
                          },
                          child: const Text('Skip'),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      flex: 3,
                      child: FilledButton.icon(
                        onPressed: _sending ? null : (isLast ? _send : () => _go(1)),
                        icon: _sending
                            ? const SizedBox.square(
                                dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                            : Icon(isLast ? Icons.send_rounded : Icons.arrow_forward_rounded),
                        label: Text(isLast ? 'Send report' : 'Next'),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _stepBody(_Step step) => switch (step) {
        _PlaceStep() => _placeStep(),
        _FeatureStep() => _featureStep(),
        _ParamStep(:final param) => param.type == ParamType.boolean ? _boolStep(param) : _numberStep(param),
        _PhotoStep() => _page(
            kicker: _kicker,
            title: 'Add a photo (optional)',
            subtitle: 'A photo helps others trust your report. A moderator checks it before anyone sees it.',
            children: [
              PhotoPickerField(
                showHeader: false,
                photos: _photos,
                pick: widget.pickPhoto,
                onChanged: (p) => setState(() => _photos = p),
              ),
            ],
          ),
        _ReviewStep() => _reviewStep(),
      };

  String get _kicker => '${_type.label} · ${widget.node?.name ?? (_name.text.trim().isEmpty ? 'New place' : _name.text.trim())}';

  Widget _page({required String title, String? kicker, String? subtitle, required List<Widget> children}) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        if (kicker != null) Text(kicker, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Semantics(header: true, child: Text(title, style: text.headlineMedium)),
        if (subtitle != null) ...[
          const SizedBox(height: 8),
          Text(subtitle, style: text.bodyLarge?.copyWith(color: context.colors.muted)),
        ],
        const SizedBox(height: 16),
        if (_index == 0) ?_distanceWarning(),
        ...children,
      ],
    );
  }

  Widget _placeStep() => _page(
        kicker: 'New place',
        title: 'What is this place?',
        subtitle: 'Nothing is on the map here yet. Name it so others can find it.',
        children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(fontSize: 18),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Place name', hintText: 'e.g. Polyclinic No. 8'),
          ),
          const SizedBox(height: 20),
          Text('Type', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          for (final e in facilityCategories.entries)
            _ChoiceCard(
              icon: categoryIcon(e.key),
              title: e.value,
              selected: _category == e.key,
              onTap: () => setState(() => _category = e.key),
              compact: true,
            ),
        ],
      );

  Widget _featureStep() => _page(
        kicker: widget.node?.name ?? (_name.text.trim().isEmpty ? null : _name.text.trim()),
        title: 'What are you checking?',
        subtitle: 'Pick one. You can send another report for the next one.',
        children: [
          for (final t in _ontology.featureTypes)
            _ChoiceCard(
              icon: featureIcon(t.key),
              title: t.label,
              subtitle: '${t.parameters.length} short questions',
              selected: _typeChosen && t.key == _type.key,
              onTap: () => _chooseType(t),
              chevron: true,
            ),
        ],
      );

  Widget _boolStep(Parameter p) {
    final c = context.colors;
    final v = _bools[p.key];
    void set(bool? x) => setState(() => _bools[p.key] = x);
    return _page(
      kicker: _kicker,
      title: p.question ?? '${p.label}?',
      children: [
        _ChoiceCard(
          icon: Icons.check_rounded,
          iconColor: c.ok,
          title: 'Yes',
          selected: _bools.containsKey(p.key) && v == true,
          onTap: () => set(true),
        ),
        _ChoiceCard(
          icon: Icons.close_rounded,
          iconColor: c.no,
          title: 'No',
          selected: _bools.containsKey(p.key) && v == false,
          onTap: () => set(false),
        ),
        _ChoiceCard(
          icon: Icons.help_outline_rounded,
          iconColor: c.unknown,
          title: 'Not sure',
          subtitle: "That's fine. It won't count for or against the place.",
          selected: _bools.containsKey(p.key) && v == null,
          onTap: () => set(null),
        ),
      ],
    );
  }

  Widget _numberStep(Parameter p) {
    final ctrl = _controller(p.key);
    final step = switch (p.unit) {
      'mm' => 10.0,
      '%' => 0.5,
      _ => 1.0,
    };
    final problem = _numberProblem(p);
    void bump(double d) {
      final cur = double.tryParse(ctrl.text.replaceAll(',', '.')) ?? p.rule?.value ?? p.plausibleMin ?? 0;
      var next = (ctrl.text.trim().isEmpty ? cur : cur + d);
      if (p.plausibleMin != null) next = next.clamp(p.plausibleMin!, p.plausibleMax ?? double.infinity);
      setState(() => ctrl.text = _num(next));
    }

    return _page(
      kicker: _kicker,
      title: p.question ?? p.label,
      subtitle: 'Measure if you can. Type the number or use − and +. No tape measure? Tap Skip.',
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(Radii.card),
            border: Border.all(color: problem == null ? context.colors.line : context.colors.no, width: 1.5),
          ),
          child: Row(
            children: [
              _StepButton(icon: Icons.remove_rounded, label: 'Less', onTap: () => bump(-step)),
              Expanded(
                child: Semantics(
                  label: '${p.label}${p.unit == null ? '' : ', in ${p.unit}'}',
                  textField: true,
                  child: TextField(
                  key: ValueKey('field-${_type.key}-${p.key}'),
                  controller: ctrl,
                  textAlign: TextAlign.center,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    hintText: '–',
                    suffix: p.unit == null ? null : Text(p.unit!, style: const TextStyle(fontSize: 18)),
                    // the unit stays visible even before a number is typed
                    suffixIcon: ctrl.text.isEmpty && p.unit != null
                        ? Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(p.unit!, style: TextStyle(fontSize: 18, color: context.colors.muted)),
                          )
                        : null,
                    suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                  ),
                ),
                ),
              ),
              _StepButton(icon: Icons.add_rounded, label: 'More', onTap: () => bump(step)),
            ],
          ),
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(problem, style: TextStyle(color: context.colors.no, fontWeight: FontWeight.w600)),
          ),
        // the rule shows once there is an answer, so it does not suggest one
        if (p.rule != null && ctrl.text.trim().isNotEmpty)
          _RuleNote(rule: p.rule!, unit: p.unit, value: double.tryParse(ctrl.text.replaceAll(',', '.'))),
      ],
    );
  }

  Widget _reviewStep() {
    final preview = _preview();
    final text = Theme.of(context).textTheme;
    final ev = preview is FeatureEvaluation ? preview : null;
    final status = ev?.score == null
        ? PlaceStatus.unknown
        : statusOfBand(_ontology.bandFor(ev!.score)?.id);
    return _page(
      kicker: _kicker,
      title: 'Check and send',
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                StatusPin(status: status, icon: featureIcon(_type.key), size: 52),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    ev == null
                        ? preview as String
                        : ev.checks.isEmpty
                            ? 'Nothing answered yet.'
                            : 'Your answers say: ${StatusStyle.of(context, status).label}. '
                                'The place gets its rating when 3 people report the same.',
                    style: text.bodyLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (ev != null)
          for (final ch in ev.checks)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(ch.passed ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  color: ch.passed ? context.colors.ok : context.colors.no),
              title: Text(ch.parameter.label),
              trailing: Text(_answer(ch.value, ch.parameter.unit), style: text.titleMedium),
            ),
        for (final p in _type.parameters)
          if (ev == null || !ev.checks.any((ch) => ch.parameter.key == p.key))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.remove_circle_outline_rounded, color: context.colors.muted),
              title: Text(p.label),
              trailing: Text('Skipped', style: text.bodyMedium),
            ),
        if (_photos.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.photo_library_rounded, color: context.colors.primary),
            title: Text('${_photos.length} ${_photos.length == 1 ? 'photo' : 'photos'}'),
          ),
      ],
    );
  }

  static String _answer(Object v, String? unit) =>
      v is bool ? (v ? 'Yes' : 'No') : '${_num((v as num).toDouble())}${unit == null ? '' : ' $unit'}';
}

String _num(double? v) {
  if (v == null) return '?';
  if (v == v.roundToDouble()) return v.toInt().toString();
  // up to 2 decimals, so 2.08 stays 2.08 (it is a rule value)
  return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}

class _RuleNote extends StatelessWidget {
  const _RuleNote({required this.rule, this.unit, this.value});

  final Rule rule;
  final String? unit;
  final double? value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final need = switch (rule.op) {
      RuleOp.max => 'Needed: ${_num(rule.value)} ${unit ?? ''} or less',
      RuleOp.min => 'Needed: ${_num(rule.value)} ${unit ?? ''} or more',
      RuleOp.isTrue => null,
    };
    final ok = value == null || need == null
        ? null
        : rule.op == RuleOp.max
            ? value! <= rule.value!
            : value! >= rule.value!;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(
        children: [
          if (ok != null) ...[
            Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, color: ok ? c.ok : c.no),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              need == null ? 'Rule source: ${rule.source}' : need.trim(),
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: ok == null ? c.muted : (ok ? c.ok : c.no),
                    fontWeight: ok == null ? null : FontWeight.w600,
                  ),
            ),
          ),
          if (need != null)
            IconButton(
              tooltip: 'Where this rule comes from',
              icon: Icon(Icons.info_outline_rounded, color: c.muted),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (d) => AlertDialog(
                  title: const Text('Where this rule comes from'),
                  content: Text('${rule.source}.\nThe app uses these international rules to score places.'),
                  actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
        tooltip: label,
        style: IconButton.styleFrom(
          minimumSize: const Size(60, 60),
          backgroundColor: context.colors.background,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        iconSize: 30,
        icon: Icon(icon),
        onPressed: onTap,
      );
}

/// A big tappable answer card.
class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.iconColor,
    this.chevron = false,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Color? iconColor;
  final bool chevron;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(top: compact ? 8 : 10),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? c.primarySoft : c.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: selected ? c.primary : c.line, width: 2),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: compact ? 60 : 76),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      width: compact ? 40 : 52,
                      height: compact ? 40 : 52,
                      decoration: BoxDecoration(color: c.background, borderRadius: BorderRadius.circular(14)),
                      child: Icon(icon, color: iconColor ?? c.primary, size: compact ? 22 : 28),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: c.ink)),
                          if (subtitle != null)
                            Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
                        ],
                      ),
                    ),
                    if (chevron)
                      Icon(Icons.chevron_right_rounded, color: c.muted)
                    else
                      Icon(
                        selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                        color: selected ? c.primary : c.muted,
                        size: 28,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm confirmation after sending, honest about verification.
class ThanksScreen extends StatelessWidget {
  const ThanksScreen({super.key, required this.result, required this.placeName, this.alreadyRated = false});

  final SubmitResult result;
  final String placeName;

  /// The place already has a public rating; this report keeps it current.
  final bool alreadyRated;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final ok = result.status == 'accepted';
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - 40),
              child: IntrinsicHeight(
                child: Column(
            children: [
              const Spacer(),
              Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(color: ok ? c.okSoft : c.partSoft, shape: BoxShape.circle),
                child: Icon(ok ? Icons.check_rounded : Icons.info_outline_rounded,
                    size: 64, color: ok ? c.ok : c.partInk),
              ),
              const SizedBox(height: 24),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(ok ? 'Thank you!' : 'Saved, with a note', style: text.headlineMedium),
              ),
              const SizedBox(height: 10),
              Text(
                ok
                    ? (alreadyRated
                            ? 'Your report for $placeName is saved and keeps its rating up to date.'
                            : 'Your report for $placeName is saved. When 3 people report the same, everyone sees the rating.') +
                        (result.photoCount > 0
                            ? ' Your ${result.photoCount == 1 ? 'photo shows' : 'photos show'} after a moderator checks ${result.photoCount == 1 ? 'it' : 'them'}.'
                            : '')
                    : result.explanation,
                textAlign: TextAlign.center,
                style: text.bodyLarge?.copyWith(color: c.muted),
              ),
              const Spacer(flex: 2),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('Done')),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Check another feature here'),
                ),
              ),
            ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
