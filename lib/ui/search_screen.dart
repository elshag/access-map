import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/models.dart';
import 'app_state.dart';
import 'place_row.dart';
import 'theme.dart';

/// The whole city (Yerevan), for search and the list.
final cityBounds = LatLngBounds(const LatLng(40.05, 44.36), const LatLng(40.32, 44.68));

/// Search by name or type. Works without location.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  Future<List<MapNode>>? _all;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _all ??= AppScope.read(context).repository.nodesIn(cityBounds);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<MapNode> _match(List<MapNode> all) {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return all..sort((a, b) => a.name.compareTo(b.name));
    return all
        .where((n) =>
            n.name.toLowerCase().contains(q) ||
            (facilityCategories[n.category] ?? '').toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 18),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search places',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            suffixIcon: _query.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(_query.clear),
                  ),
          ),
        ),
      ),
      body: FutureBuilder<List<MapNode>>(
        future: _all,
        builder: (context, snap) {
          if (snap.hasError) {
            return const _Empty(icon: Icons.cloud_off_rounded, text: 'Could not load places. Check your connection.');
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final results = _match([...snap.data!]);
          if (results.isEmpty) {
            return _Empty(icon: Icons.search_off_rounded, text: 'No place called “${_query.text.trim()}”.');
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 24),
            itemCount: results.length,
            separatorBuilder: (_, _) => Divider(indent: 76, color: c.line),
            itemBuilder: (context, i) => PlaceRow(
              node: results[i],
              onTap: () => Navigator.pop(context, results[i]),
            ),
          );
        },
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: context.colors.muted),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      );
}
