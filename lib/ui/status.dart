import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/needs.dart';
import 'theme.dart';

/// Colour, words and shape of a status. Shape + glyph + colour together, so
/// colour is never the only signal (WCAG 1.4.1).
class StatusStyle {
  const StatusStyle({
    required this.color,
    required this.soft,
    required this.text,
    required this.label,
    required this.short,
  });

  /// Solid fill of the pin.
  final Color color;

  /// Background of badges and fact tiles.
  final Color soft;

  /// Text colour that passes 4.5:1 on [soft] and on the surface.
  final Color text;

  /// "Accessible", "Partly accessible"...
  final String label;

  /// One word for tight places.
  final String short;

  static StatusStyle of(BuildContext context, PlaceStatus s) {
    final c = context.colors;
    return switch (s) {
      PlaceStatus.accessible => StatusStyle(
          color: c.ok, soft: c.okSoft, text: c.ok, label: 'Accessible', short: 'Accessible'),
      PlaceStatus.partial => StatusStyle(
          color: c.part, soft: c.partSoft, text: c.partInk, label: 'Partly accessible', short: 'Partly'),
      PlaceStatus.notAccessible => StatusStyle(
          color: c.no, soft: c.noSoft, text: c.no, label: 'Not accessible', short: 'Not accessible'),
      PlaceStatus.unknown => StatusStyle(
          color: c.unknown, soft: c.unknownSoft, text: c.unknown, label: 'Not checked yet', short: 'New'),
    };
  }
}

/// Icon for the type of place, drawn inside the pin.
IconData categoryIcon(String category) => switch (category) {
      'hospital' => Icons.local_hospital_rounded,
      'clinic' => Icons.medical_services_rounded,
      'pharmacy' => Icons.medication_rounded,
      'dental' => Icons.mood_rounded,
      'laboratory' => Icons.science_rounded,
      _ => Icons.place_rounded,
    };

/// A map pin: circle (accessible), rounded square (partly), octagon (not
/// accessible) or dashed ring (not checked), with the place type inside.
class StatusPin extends StatelessWidget {
  const StatusPin({
    super.key,
    required this.status,
    required this.icon,
    this.size = 44,
  });

  final PlaceStatus status;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = StatusStyle.of(context, status);
    final glyph = switch (status) {
      PlaceStatus.unknown => c.unknown,
      PlaceStatus.partial => const Color(0xFF14181F),
      _ => c.onStatus,
    };
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _PinPainter(
          status: status,
          fill: status == PlaceStatus.unknown ? c.surface : s.color,
          ring: status == PlaceStatus.unknown ? c.unknown : c.surface,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: Icon(
                status == PlaceStatus.unknown ? Icons.question_mark_rounded : icon,
                size: size * 0.46,
                color: glyph,
              ),
            ),
            if (status != PlaceStatus.unknown)
              Positioned(
                right: -size * 0.08,
                bottom: -size * 0.08,
                child: Container(
                  width: size * 0.42,
                  height: size * 0.42,
                  decoration: BoxDecoration(
                    color: c.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: s.color, width: size * 0.045),
                  ),
                  child: Icon(statusGlyph(status), size: size * 0.28, color: s.text),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Small sign in the pin's corner: check, half, or a bar.
IconData statusGlyph(PlaceStatus s) => switch (s) {
      PlaceStatus.accessible => Icons.check_rounded,
      PlaceStatus.partial => Icons.contrast_rounded,
      PlaceStatus.notAccessible => Icons.remove_rounded,
      PlaceStatus.unknown => Icons.question_mark_rounded,
    };

class _PinPainter extends CustomPainter {
  _PinPainter({required this.status, required this.fill, required this.ring});

  final PlaceStatus status;
  final Color fill;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final stroke = w * 0.065;
    final r = w / 2 - stroke;
    final center = Offset(w / 2, w / 2);
    final path = switch (status) {
      PlaceStatus.accessible || PlaceStatus.unknown => Path()..addOval(Rect.fromCircle(center: center, radius: r)),
      PlaceStatus.partial => Path()
        ..addRRect(RRect.fromRectAndRadius(
          Rect.fromCircle(center: center, radius: r * 0.9),
          Radius.circular(w * 0.22),
        )),
      PlaceStatus.notAccessible => _octagon(center, r),
    };
    canvas.drawShadow(path, Colors.black, 3, false);
    canvas.drawPath(path, Paint()..color = fill);
    final outline = Paint()
      ..color = ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeJoin = StrokeJoin.round;
    if (status == PlaceStatus.unknown) {
      // dashed ring
      const dashes = 12;
      for (var i = 0; i < dashes; i++) {
        final a = 2 * math.pi * i / dashes;
        canvas.drawArc(Rect.fromCircle(center: center, radius: r), a, math.pi / dashes, false, outline);
      }
    } else {
      canvas.drawPath(path, outline);
    }
  }

  static Path _octagon(Offset c, double r) {
    final p = Path();
    for (var i = 0; i < 8; i++) {
      final a = math.pi / 8 + i * math.pi / 4;
      final pt = Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a));
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    return p..close();
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.status != status || old.fill != fill || old.ring != ring;
}

/// Pill with the score, e.g. "92", or a word when there is no score.
class ScoreBadge extends StatelessWidget {
  const ScoreBadge({super.key, required this.status, this.score, this.withLabel = false});

  final PlaceStatus status;
  final int? score;
  final bool withLabel;

  @override
  Widget build(BuildContext context) {
    final s = StatusStyle.of(context, status);
    final text = score == null ? s.short : (withLabel ? '$score · ${s.label}' : '$score');
    return Container(
      constraints: const BoxConstraints(minHeight: 32, minWidth: 40),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: s.soft, borderRadius: BorderRadius.circular(100)),
      child: Text(
        text,
        style: TextStyle(color: s.text, fontWeight: FontWeight.w700, fontSize: 15),
      ),
    );
  }
}

/// Score ring that fills once when shown. Static under Reduce Motion.
class ScoreRing extends StatelessWidget {
  const ScoreRing({super.key, required this.status, required this.score, this.size = 96});

  final PlaceStatus status;
  final int? score;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = StatusStyle.of(context, status);
    final target = (score ?? 0) / 100;
    final still = MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: still ? target : 0, end: target),
      duration: still ? Duration.zero : const Duration(milliseconds: 1100),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _RingPainter(value: v, color: s.color, track: s.soft),
          child: Center(
            child: score == null
                ? Icon(Icons.question_mark_rounded, color: s.text, size: size * 0.4)
                : Padding(
                    padding: EdgeInsets.all(size * 0.18),
                    child: FittedBox(
                      child: Text('$score',
                          textScaler: TextScaler.noScaling, // the ring itself is the size cue
                          style: TextStyle(fontSize: size * 0.31, fontWeight: FontWeight.w700, color: context.colors.ink)),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.color, required this.track});

  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.1;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, p..color = track);
    if (value > 0) canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * value, false, p..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}
