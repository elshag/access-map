import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../data/location.dart';
import '../data/models.dart';
import 'app_state.dart';
import 'map_screen.dart';
import 'place_actions.dart';
import 'place_row.dart';
import 'search_screen.dart';
import 'theme.dart';

/// Nearby places as a list: the same data as the map, easier with a screen
/// reader or large text.
class ListScreen extends StatefulWidget {
  const ListScreen({super.key});

  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  Future<List<MapNode>>? _all;
  LatLng _from = yerevanCenter;
  bool _fromMe = false;
  String? _category;
  int _seenRevision = -1;
  final _distance = const Distance();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rev = AppScope.of(context).revision;
    if (rev != _seenRevision) {
      _seenRevision = rev;
      _all = AppScope.read(context).repository.nodesIn(cityBounds);
    }
  }

  bool _askedLocation = false;

  @override
  void initState() {
    super.initState();
    // distances from the person by default; quietly falls back to the centre
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_askedLocation) return;
      _askedLocation = true;
      final fix = await currentFix();
      if (fix != null && mounted) {
        setState(() {
          _from = fix.position;
          _fromMe = true;
        });
      }
    });
  }

  void _reload() {
    final next = AppScope.read(context).repository.nodesIn(cityBounds);
    setState(() {
      _all = next;
    });
  }

  Future<void> _useMyLocation() async {
    final messenger = ScaffoldMessenger.of(context);
    final fix = await currentFix();
    if (!mounted) return;
    if (fix == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Location is off, so distances are from the city centre.')));
      return;
    }
    setState(() {
      _from = fix.position;
      _fromMe = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final app = AppScope.of(context);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            _reload();
            await _all?.catchError((_) => <MapNode>[]);
          },
          child: FutureBuilder<List<MapNode>>(
            future: _all,
            builder: (context, snap) {
              final nodes = [...?snap.data]
                ..removeWhere((n) => _category != null && n.category != _category)
                ..sort((a, b) => _distance(_from, a.position).compareTo(_distance(_from, b.position)));
              return CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(header: true, child: Text('Nearby', style: text.headlineMedium)),
                          const SizedBox(height: 2),
                          Text(
                            [
                              if (app.needsPhrase != null) 'For ${app.needsPhrase}',
                              _fromMe ? 'nearest to you first' : 'nearest to the city centre first',
                            ].join(' · '),
                            style: text.bodyMedium,
                          ),
                          if (!_fromMe)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                                onPressed: _useMyLocation,
                                icon: const Icon(Icons.my_location_rounded),
                                label: const Text('Sort by my location'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Row(
                        children: [
                          _catChip(null, 'All'),
                          for (final e in facilityCategories.entries)
                            if (e.key != 'other') _catChip(e.key, e.value),
                        ],
                      ),
                    ),
                  ),
                  if (snap.hasError)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('Could not load places. Check your connection.'),
                            const SizedBox(height: 8),
                            FilledButton.tonal(onPressed: _reload, child: const Text('Try again')),
                          ],
                        ),
                      ),
                    )
                  else if (!snap.hasData)
                    const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
                  else if (nodes.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: Text('No places of this type yet.')),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      sliver: SliverList.separated(
                        itemCount: nodes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, i) => Material(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(Radii.card),
                          child: PlaceRow(
                            node: nodes[i],
                            distanceMeters: _distance(_from, nodes[i].position),
                            onTap: () => openPlace(context, nodes[i]),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _catChip(String? key, String label) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: _category == key,
          showCheckmark: false,
          onSelected: (_) => setState(() => _category = key),
        ),
      );
}
