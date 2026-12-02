import 'package:flutter/material.dart';

import '../data/moderation.dart';
import '../data/repository.dart';
import '../ontology/ontology.dart';

/// Opens the moderator area: sign-in first unless already signed in.
Future<void> openModeration(BuildContext context, ModerationApi api, Ontology ontology) async {
  final signedIn = await api.isModerator().catchError((_) => false);
  if (!context.mounted) return;
  if (!signedIn) {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ModeratorLoginScreen(api: api)),
    );
    if (ok != true || !context.mounted) return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => ModeratorScreen(api: api, ontology: ontology)),
  );
}

class ModeratorLoginScreen extends StatefulWidget {
  const ModeratorLoginScreen({super.key, required this.api});

  final ModerationApi api;

  @override
  State<ModeratorLoginScreen> createState() => _ModeratorLoginScreenState();
}

class _ModeratorLoginScreenState extends State<ModeratorLoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.signIn(_email.text, _password.text);
      if (mounted) Navigator.pop(context, true);
    } on RepositoryException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Could not sign in. Check your connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Moderator sign-in')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('For people who review reports and photos. '
              'Reporting places does not need an account.'),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _signIn(),
            decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _signIn,
            child: _busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Sign in'),
          ),
        ],
      ),
    );
  }
}

/// The review queue: photos, flagged reports, places whose reports disagree.
class ModeratorScreen extends StatefulWidget {
  const ModeratorScreen({super.key, required this.api, required this.ontology});

  final ModerationApi api;
  final Ontology ontology;

  @override
  State<ModeratorScreen> createState() => _ModeratorScreenState();
}

class _ModeratorScreenState extends State<ModeratorScreen> {
  ModerationQueue? _queue;
  String? _error;
  final _working = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final q = await widget.api.queue();
      if (mounted) {
        setState(() {
          _queue = q;
          _error = null;
        });
      }
    } on RepositoryException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load the queue. Check your connection.');
    }
  }

  Future<void> _signOut() async {
    await widget.api.signOut();
    if (mounted) Navigator.pop(context);
  }

  /// Asks for a note; returns null when cancelled.
  Future<String?> _askNote(String title, {required bool required}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: c,
            autofocus: true,
            maxLines: 2,
            onChanged: (_) => setD(() {}),
            decoration: InputDecoration(
              labelText: required ? 'Reason (required)' : 'Reason (optional)',
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: required && c.text.trim().isEmpty ? null : () => Navigator.pop(d, c.text.trim()),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _decide(QueueReport r, {required bool photos, required bool positive}) async {
    String? note;
    if (!positive) {
      note = await _askNote(
        photos ? 'Hide these photos?' : 'Reject this report?',
        required: !photos,
      );
      if (note == null) return;
    }
    setState(() => _working.add(r.reportId));
    try {
      if (photos) {
        await widget.api.reviewPhotos(r, positive ? 'approved' : 'hidden', note: _blank(note));
      } else {
        await widget.api.reviewReport(r, positive ? 'accepted' : 'rejected', note: _blank(note));
      }
      if (!mounted) return;
      setState(() {
        final q = _queue!;
        _queue = ModerationQueue(
          photos: photos ? (q.photos.where((x) => x.reportId != r.reportId).toList()) : q.photos,
          flagged: photos ? q.flagged : (q.flagged.where((x) => x.reportId != r.reportId).toList()),
          disputed: q.disputed,
        );
      });
      _snack(switch ((photos, positive)) {
        (true, true) => 'Photos approved. They show once the place is verified.',
        (true, false) => 'Photos hidden.',
        (false, true) => 'Report accepted. The place is re-checked within 5 minutes.',
        (false, false) => 'Report rejected. The place is re-checked within 5 minutes.',
      });
    } on RepositoryException catch (e) {
      _snack(e.message);
      // e.g. the report changed since the queue was loaded
      if (e.message.contains('Reload')) _load();
    } catch (_) {
      _snack('Could not save. Check your connection.');
    } finally {
      if (mounted) setState(() => _working.remove(r.reportId));
    }
  }

  String? _blank(String? s) => (s == null || s.isEmpty) ? null : s;

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final q = _queue;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Review queue'),
          actions: [
            IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _load),
            TextButton(onPressed: _signOut, child: const Text('Sign out')),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Photos (${q?.photos.length ?? '…'})'),
              Tab(text: 'Flagged (${q?.flagged.length ?? '…'})'),
              Tab(text: 'Disagreements (${q?.disputed.length ?? '…'})'),
            ],
          ),
        ),
        body: _error != null
            ? _Message(_error!, action: TextButton(onPressed: _load, child: const Text('Try again')))
            : q == null
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    children: [
                      _list(q.photos, 'No photos waiting for review.', (r) => _ReportCard(
                            report: r,
                            api: widget.api,
                            ontology: widget.ontology,
                            busy: _working.contains(r.reportId),
                            negative: 'Hide',
                            positive: 'Approve',
                            onNegative: () => _decide(r, photos: true, positive: false),
                            onPositive: () => _decide(r, photos: true, positive: true),
                          )),
                      _list(q.flagged, 'No flagged reports.', (r) => _ReportCard(
                            report: r,
                            api: widget.api,
                            ontology: widget.ontology,
                            busy: _working.contains(r.reportId),
                            negative: 'Reject',
                            positive: 'Accept',
                            onNegative: () => _decide(r, photos: false, positive: false),
                            onPositive: () => _decide(r, photos: false, positive: true),
                          )),
                      _disputed(q.disputed),
                    ],
                  ),
      ),
    );
  }

  Widget _list(List<QueueReport> items, String empty, Widget Function(QueueReport) card) =>
      RefreshIndicator(
        onRefresh: _load,
        child: items.isEmpty
            ? ListView(children: [_Message(empty)])
            : ListView(padding: const EdgeInsets.all(12), children: [for (final r in items) card(r)]),
      );

  Widget _disputed(List<DisputedPlace> items) => RefreshIndicator(
        onRefresh: _load,
        child: items.isEmpty
            ? ListView(children: const [_Message('No places with disagreeing reports.')])
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('Reports for these places disagree, so they are not rated. '
                        'Reject wrong reports in Flagged, or wait for more reporters.'),
                  ),
                  for (final p in items)
                    Card(
                      child: ListTile(
                        title: Text(p.nodeName),
                        subtitle: Text('${p.reporters} reporters\n${p.issues.join('\n')}'),
                        isThreeLine: true,
                      ),
                    ),
                ],
              ),
      );
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [Text(text, textAlign: TextAlign.center), ?action],
        ),
      );
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.api,
    required this.ontology,
    required this.busy,
    required this.negative,
    required this.positive,
    required this.onNegative,
    required this.onPositive,
  });

  final QueueReport report;
  final ModerationApi api;
  final Ontology ontology;
  final bool busy;
  final String negative;
  final String positive;
  final VoidCallback onNegative;
  final VoidCallback onPositive;

  static const _flagText = {
    'too_far': 'Sent from far away',
    'no_location': 'Sent without location',
    'low_accuracy': 'GPS was not accurate',
    'resubmitted_after_rejection': 'Sent again after a moderator rejected it',
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final type = ontology.featureTypes.where((t) => t.key == report.featureType).firstOrNull;
    final flag = report.flagReason;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(report.nodeName, style: text.titleMedium),
            Text('${type?.label ?? report.featureType} · ${_date(report.createdAt)}', style: text.bodySmall),
            if (flag != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  [
                    _flagText[flag] ?? flag,
                    if (report.distanceMeters != null) '${report.distanceMeters!.round()} m from the place',
                    if (report.accuracyMeters != null) 'accuracy ${report.accuracyMeters!.round()} m',
                  ].join(' · '),
                  style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 6),
            for (final e in report.params.entries) Text('${_label(type, e.key)}: ${_value(type, e.key, e.value)}'),
            if (report.photos.isNotEmpty) _Photos(api: api, names: report.photos),
            const SizedBox(height: 8),
            if (report.own)
              Text('Your own report. Another moderator must review it.', style: text.bodySmall)
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: busy ? null : onNegative, child: Text(negative)),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: busy ? null : onPositive, child: Text(positive)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  static String _date(DateTime d) {
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  static String _label(FeatureType? t, String key) =>
      t?.parameters.where((p) => p.key == key).firstOrNull?.label ?? key;

  static String _value(FeatureType? t, String key, Object? v) {
    if (v is bool) return v ? 'Yes' : 'No';
    final unit = t?.parameters.where((p) => p.key == key).firstOrNull?.unit;
    return '$v${unit == null ? '' : ' $unit'}';
  }
}

class _Photos extends StatefulWidget {
  const _Photos({required this.api, required this.names});

  final ModerationApi api;
  final List<String> names;

  @override
  State<_Photos> createState() => _PhotosState();
}

class _PhotosState extends State<_Photos> {
  late final Future<List<String>> _urls = widget.api.photoUrls(widget.names);

  void _open(String url) => showDialog<void>(
        context: context,
        builder: (c) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Center(child: InteractiveViewer(child: Image.network(url))),
              SafeArea(
                child: IconButton(
                  color: Colors.white,
                  tooltip: 'Close photo',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(c),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => FutureBuilder<List<String>>(
        future: _urls,
        builder: (context, snap) {
          final urls = snap.data ?? const [];
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SizedBox(
              height: 120,
              child: snap.connectionState != ConnectionState.done
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: urls.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, i) => InkWell(
                        onTap: () => _open(urls[i]),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            urls[i],
                            width: 120,
                            height: 120,
                            fit: BoxFit.cover,
                            semanticLabel: 'Report photo ${i + 1}',
                            errorBuilder: (_, _, _) => const SizedBox(
                              width: 120,
                              height: 120,
                              child: Icon(Icons.broken_image),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          );
        },
      );
}
