import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/location.dart';
import '../data/models.dart';
import '../data/needs.dart';
import 'app_state.dart';
import 'needs_picker.dart';
import 'place_actions.dart';
import 'place_row.dart';
import 'search_screen.dart';
import 'status.dart';
import 'theme.dart';

const yerevanCenter = LatLng(40.1811, 44.5126);

/// Muted map: low saturation so the status pins are the only strong colour.
const _muted = ColorFilter.matrix(<double>[
  0.62, 0.30, 0.08, 0, 14, //
  0.22, 0.70, 0.08, 0, 14, //
  0.22, 0.30, 0.48, 0, 14, //
  0, 0, 0, 1, 0,
]);

/// Dark mode: inverted, desaturated tiles.
const _mutedDark = ColorFilter.matrix(<double>[
  -0.55, -0.30, -0.08, 0, 215, //
  -0.22, -0.63, -0.08, 0, 215, //
  -0.22, -0.30, -0.41, 0, 222, //
  0, 0, 0, 1, 0,
]);

enum _Quick { accessibleOnly, toilet }

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => MapScreenState();
}

class MapScreenState extends State<MapScreen> {
  final _map = MapController();
  final _distance = const Distance();
  List<MapNode> _nodes = const [];
  final _quick = <_Quick>{};
  bool _loading = false;
  String? _error;
  Timer? _debounce;
  int _seenRevision = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rev = AppScope.of(context).revision;
    if (rev != _seenRevision) {
      _seenRevision = rev;
      if (_ready) _load();
    }
  }

  bool _ready = false;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  int _request = 0;

  Future<void> _load() async {
    final app = AppScope.read(context);
    final mine = ++_request;
    setState(() => _loading = true);
    try {
      final nodes = await app.repository.nodesIn(_map.camera.visibleBounds);
      if (mine != _request) return; // a newer load is on its way
      if (mounted) {
        setState(() {
          _nodes = nodes;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load places. Check your connection.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onMove() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  Future<void> _locate() async {
    final messenger = ScaffoldMessenger.of(context);
    final fix = await currentFix();
    if (!mounted) return;
    if (fix == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Location is off. You can still move the map by hand.')));
      return;
    }
    setState(() => _me = fix.position);
    _map.move(fix.position, 17);
  }

  LatLng? _me;

  /// Centres the map on a place and opens its card (used by search).
  Future<void> focus(MapNode node) async {
    _map.move(node.position, 17);
    await openPlace(context, node);
  }

  List<MapNode> _visible(AppState app) => _nodes.where((n) {
        if (_quick.contains(_Quick.accessibleOnly) &&
            statusFor(n, app.needs, app.engine.ontology).status != PlaceStatus.accessible) {
          return false;
        }
        if (_quick.contains(_Quick.toilet) &&
            statusOfBand(app.engine.ontology.bandFor(n.featureScores['toilet'])?.id) != PlaceStatus.accessible) {
          return false;
        }
        return true;
      }).toList();

  MapNode? _nearest(AppState app, List<MapNode> nodes) {
    final center = _me ?? (_ready ? _map.camera.center : yerevanCenter);
    MapNode? best;
    var bestD = double.infinity;
    for (final n in nodes) {
      if (statusFor(n, app.needs, app.engine.ontology).status != PlaceStatus.accessible) continue;
      final d = _distance(center, n.position);
      if (d < bestD) {
        bestD = d;
        best = n;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final visible = _visible(app);
    final nearest = _nearest(app, visible);
    final top = MediaQuery.paddingOf(context).top;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: yerevanCenter,
              initialZoom: 14,
              backgroundColor: c.background,
              onMapReady: () {
                _ready = true;
                _load();
              },
              onPositionChanged: (_, _) => _onMove(),
              onLongPress: (_, point) => startReport(context, pin: point),
            ),
            children: [
              if (app.showTiles)
                ColorFiltered(
                  colorFilter: dark ? _mutedDark : _muted,
                  child: TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'am.university.access_map',
                  ),
                ),
              MarkerLayer(
                markers: [
                  for (final n in visible)
                    Marker(
                      point: n.position,
                      width: 52,
                      height: 52,
                      child: _Pin(node: n, onTap: () => openPlace(context, n)),
                    ),
                  if (_me != null)
                    Marker(
                      point: _me!,
                      width: 28,
                      height: 28,
                      child: Semantics(
                        label: 'You are here',
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.light.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 4),
                            boxShadow: [BoxShadow(color: AppColors.light.primary.withValues(alpha: 0.25), spreadRadius: 8)],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (app.showTiles)
                const RichAttributionWidget(
                  alignment: AttributionAlignment.bottomLeft,
                  attributions: [TextSourceAttribution('OpenStreetMap contributors')],
                ),
            ],
          ),
          Positioned(
            top: top + 8,
            left: 16,
            right: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SearchPill(
                  onTap: () async {
                    final picked = await Navigator.push<MapNode>(
                      context,
                      MaterialPageRoute(builder: (_) => const SearchScreen()),
                    );
                    if (picked != null && mounted) focus(picked);
                  },
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      _NeedsChip(app: app),
                      const SizedBox(width: 8),
                      _quickChip(_Quick.accessibleOnly, 'Accessible only', null),
                      const SizedBox(width: 8),
                      _quickChip(_Quick.toilet, 'Accessible toilet', Icons.wc_rounded),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_loading)
            Positioned(
              top: top,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 3, backgroundColor: Colors.transparent, color: c.primary),
            ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton(
                  heroTag: 'locate',
                  tooltip: 'Show where I am',
                  backgroundColor: c.surface,
                  foregroundColor: c.ink,
                  shape: const CircleBorder(),
                  onPressed: _locate,
                  child: const Icon(Icons.my_location_rounded),
                ),
                const SizedBox(height: 12),
                if (_error != null)
                  _Card(
                    child: Row(
                      children: [
                        Icon(Icons.cloud_off_rounded, color: c.no),
                        const SizedBox(width: 12),
                        Expanded(child: Text(_error!, style: Theme.of(context).textTheme.bodyLarge)),
                        TextButton(onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  )
                else if (nearest != null)
                  _Card(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Accessible near here', style: Theme.of(context).textTheme.bodyMedium),
                        PlaceRow(
                          node: nearest,
                          dense: true,
                          distanceMeters: _me == null ? null : _distance(_me!, nearest.position),
                          onTap: () => openPlace(context, nearest),
                        ),
                      ],
                    ),
                  )
                else if (!_loading && visible.isEmpty)
                  _Card(
                    child: Text(
                      _quick.isEmpty
                          ? 'No places here yet. Press and hold the map to add one.'
                          : 'Nothing matches these filters here.',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickChip(_Quick q, String label, IconData? icon) {
    final on = _quick.contains(q);
    return FilterChip(
      avatar: on || icon == null ? null : Icon(icon, size: 20),
      label: Text(label),
      selected: on,
      showCheckmark: true,
      onSelected: (v) => setState(() => v ? _quick.add(q) : _quick.remove(q)),
    );
  }
}

class _NeedsChip extends StatelessWidget {
  const _NeedsChip({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final needs = [for (final n in Need.values) if (app.needs.contains(n)) n];
    final label = needs.isEmpty
        ? 'Everyone'
        : needs.length == 1
            ? needs.single.label
            : '${needs.length} needs';
    return ActionChip(
      avatar: Icon(needs.isEmpty ? Icons.people_alt_rounded : needIcon(needs.first), size: 20),
      label: Row(mainAxisSize: MainAxisSize.min, children: [Text(label), const Icon(Icons.expand_more_rounded, size: 20)]),
      tooltip: 'Choose what to check for',
      onPressed: () => showNeedsSheet(context),
    );
  }
}

class _SearchPill extends StatelessWidget {
  const _SearchPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: 'Search places',
      excludeSemantics: true,
      child: Material(
        color: c.surface,
        elevation: 3,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(100),
        child: InkWell(
          borderRadius: BorderRadius.circular(100),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: [
                const SizedBox(width: 18),
                Icon(Icons.search_rounded, color: c.ink),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Search places',
                      style: TextStyle(fontSize: 17, color: c.muted), overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: context.colors.surface,
        elevation: 4,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(Radii.card),
        child: Padding(padding: padding, child: SizedBox(width: double.infinity, child: child)),
      );
}

class _Pin extends StatelessWidget {
  const _Pin({required this.node, required this.onTap});

  final MapNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = statusFor(node, app.needs, app.engine.ontology);
    final style = StatusStyle.of(context, s.status);
    return Semantics(
      button: true,
      label: '${node.name}, ${style.label}${s.score != null ? ', ${s.score} of 100' : ''}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Center(child: StatusPin(status: s.status, icon: categoryIcon(node.category))),
      ),
    );
  }
}
