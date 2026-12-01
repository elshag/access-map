import 'package:flutter/material.dart';

/// Colors and icons for rating bands. Icons and text always accompany the
/// color, so the map does not rely on color alone (WCAG 1.4.1).
class BandStyle {
  const BandStyle(this.color, this.icon, this.label);

  final Color color;
  final IconData icon;
  final String label;

  static BandStyle of(String? band, {bool pending = false}) {
    if (pending) {
      return const BandStyle(Color(0xFF546E7A), Icons.hourglass_top, 'Waiting for verification');
    }
    return switch (band) {
      'accessible' => const BandStyle(Color(0xFF1B7F3B), Icons.accessible_forward, 'Accessible'),
      'partial' => const BandStyle(Color(0xFFB26A00), Icons.accessible, 'Partially accessible'),
      'inaccessible' => const BandStyle(Color(0xFFC62828), Icons.not_accessible, 'Not accessible'),
      _ => const BandStyle(Color(0xFF757575), Icons.help_outline, 'Not rated yet'),
    };
  }
}

class RatingBadge extends StatelessWidget {
  const RatingBadge({super.key, required this.rating, required this.band, this.pending = false});

  final int? rating;
  final String? band;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final s = BandStyle.of(band, pending: pending);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(s.icon, color: Colors.white, size: 18),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              rating == null || pending ? s.label : '$rating · ${s.label}',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
