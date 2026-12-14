import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../models/plans.dart';

/// The bolt on the You tab's Plan tile. Free is a still bolt. Peek is an orange bolt that flickers and throws four
/// sparks. Spotlight is a gold bolt with eight sparks and a soft glow. Only the bolt moves; the tile stays as it is.
class PlanIcon extends StatefulWidget {
  const PlanIcon({super.key, required this.tier, this.size = 22});
  final PlanTier tier;
  final double size;

  @override
  State<PlanIcon> createState() => _PlanIconState();
}

class _PlanIconState extends State<PlanIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 3));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final tier = widget.tier;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final color = switch (tier) {
      PlanTier.free => c.ink,
      PlanTier.peek => c.accent,
      PlanTier.spotlight => c.gold,
    };
    final box = widget.size * 2.4;
    final bolt = Icon(PhosphorIconsFill.lightning, size: widget.size, color: color);
    if (tier == PlanTier.free || reduce) {
      _c.stop();
      return SizedBox(
        width: box,
        height: box,
        child: Center(child: bolt),
      );
    }
    if (!_c.isAnimating) _c.repeat();
    return Semantics(
      label: '${tier.label} plan',
      child: ExcludeSemantics(
        child: SizedBox(
          width: box,
          height: box,
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) {
              final secs = _c.value * 3.0;
              final cycle = (secs % 1.5) / 1.5;
              // Two small shakes at the start of every 1.5 s cycle.
              final (dx, dy) = _flicker(cycle);
              return CustomPaint(
                painter: _SparkPainter(secs: secs, color: color, spotlight: tier == PlanTier.spotlight),
                child: Center(
                  child: Transform.translate(offset: Offset(dx, dy), child: bolt),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  static (double, double) _flicker(double t) {
    if (t < .08) return (-1 * t / .08, 1 * t / .08);
    if (t < .16) return (-1 + 2 * (t - .08) / .08, 1 - (t - .08) / .08);
    if (t < .24) return (1 - (t - .16) / .08, -(t - .16) / .08);
    if (t < .32) return (0, -1 + (t - .24) / .08);
    return (0, 0);
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({required this.secs, required this.color, required this.spotlight});
  final double secs;
  final Color color;
  final bool spotlight;

  // (angle in degrees, phase of the 1.5 s cycle)
  static const _peek = [(-35.0, 0.0), (35.0, .333), (145.0, .667), (215.0, .167)];
  static const _spot = [
    (-35.0, 0.0),
    (35.0, .333),
    (145.0, .667),
    (215.0, .167),
    (0.0, .5),
    (180.0, .833),
    (-80.0, .6),
    (100.0, .067),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    if (spotlight) {
      // A soft glow that pulses once every 3 s.
      final p = secs / 3.0;
      final g = p < .4 ? 0.0 : (p < .46 ? (p - .4) / .06 : (p < .7 ? 1 - (p - .46) / .24 : 0.0));
      if (g > 0) {
        final r = size.width * .42;
        canvas.drawCircle(
          o,
          r,
          Paint()
            ..shader = RadialGradient(
              colors: [
                color.withValues(alpha: .45 * g),
                color.withValues(alpha: 0),
              ],
            ).createShader(Rect.fromCircle(center: o, radius: r)),
        );
      }
    }
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final (deg, phase) in spotlight ? _spot : _peek) {
      final t = ((secs % 1.5) / 1.5 + phase) % 1.0;
      double alpha, dist, len;
      if (t < .1) {
        final k = t / .1;
        alpha = k;
        dist = 12 + 5 * k;
        len = 9 * (.2 + .8 * k);
      } else if (t < .3) {
        final k = (t - .1) / .2;
        alpha = 1 - k;
        dist = 17 + 9 * k;
        len = 9 * (1 - .7 * k);
      } else {
        continue;
      }
      final a = deg * math.pi / 180;
      final dir = Offset(math.cos(a), math.sin(a));
      final start = o + dir * dist * (size.width / 53);
      canvas.drawLine(start, start + dir * len * (size.width / 53), paint..color = color.withValues(alpha: alpha));
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.secs != secs || old.color != color || old.spotlight != spotlight;
}
