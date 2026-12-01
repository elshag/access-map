import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/location.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../ontology/rating_engine.dart';
import 'band_style.dart';
import 'node_sheet.dart';
import 'report_form_screen.dart';

const yerevanCenter = LatLng(40.1811, 44.5126);

class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.engine,
    required this.repository,
    this.showTiles = true,
  });

  final RatingEngine engine;
  final AccessRepository repository;

  /// Off in widget tests (no network).
  final bool showTiles;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _map = MapController();
  List<MapNode> _nodes = const [];
  String? _bandFilter;
  bool _loading = false;
  String? _error;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final nodes = await widget.repository.nodesIn(_map.camera.visibleBounds);
      if (mounted) {
        setState(() {
          _nodes = nodes;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load places');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onMove() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  Future<void> _openForm({required LatLng pin, MapNode? node}) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ReportFormScreen(
          engine: widget.engine,
          repository: widget.repository,
          pin: pin,
          node: node,
        ),
      ),
    );
    if (changed == true) _load();
  }

  void _openNode(MapNode n) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (c) => NodeSheet(
          node: n,
          engine: widget.engine,
          onReport: () {
            Navigator.pop(c);
            _openForm(pin: n.position, node: n);
          },
        ),
      );

  Future<void> _reportHere() async {
    final fix = await currentFix();
    if (!mounted) return;
    if (fix == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Location is off. Long-press the map to drop a pin instead.'),
      ));
      return;
    }
    _map.move(fix.position, 18);
    _openForm(pin: fix.position);
  }

  List<MapNode> get _visible => _bandFilter == null
      ? _nodes
      : _nodes.where((n) => !n.isPending && n.ratingBand == _bandFilter).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Access Map'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(label: Text(widget.repository.modeLabel)),
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: yerevanCenter,
              initialZoom: 14,
              onMapReady: _load,
              onPositionChanged: (_, _) => _onMove(),
              onLongPress: (_, point) => _openForm(pin: point),
            ),
            children: [
              if (widget.showTiles)
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'am.university.access_map',
                ),
              MarkerLayer(
                markers: [
                  for (final n in _visible)
                    Marker(
                      point: n.position,
                      width: 44,
                      height: 44,
                      child: _Pin(node: n, onTap: () => _openNode(n)),
                    ),
                ],
              ),
              if (widget.showTiles)
                const RichAttributionWidget(
                  attributions: [TextSourceAttribution('OpenStreetMap contributors')],
                ),
            ],
          ),
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filter(null, 'All'),
                  _filter('accessible', 'Accessible'),
                  _filter('partial', 'Partial'),
                  _filter('inaccessible', 'Not accessible'),
                ],
              ),
            ),
          ),
          if (_loading)
            const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator()),
          if (_error != null)
            Positioned(
              bottom: 96,
              left: 16,
              right: 16,
              child: Material(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(8),
                child: ListTile(
                  title: Text(_error!),
                  trailing: TextButton(onPressed: _load, child: const Text('Retry')),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _reportHere,
        icon: const Icon(Icons.my_location),
        label: const Text('Report where I am'),
      ),
    );
  }

  Widget _filter(String? band, String label) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilterChip(
          label: Text(label),
          selected: _bandFilter == band,
          onSelected: (_) => setState(() => _bandFilter = band),
        ),
      );
}

class _Pin extends StatelessWidget {
  const _Pin({required this.node, required this.onTap});

  final MapNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = BandStyle.of(node.ratingBand, pending: node.isPending);
    return Semantics(
      button: true,
      label: '${node.name}, ${s.label}'
          '${node.rating != null && !node.isPending ? ', ${node.rating} of 100' : ''}',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: s.color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
          ),
          child: Icon(s.icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}
