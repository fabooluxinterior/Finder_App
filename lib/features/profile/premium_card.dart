import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../models/access.dart';

/// The "Premium member" card shown on the person's own You screen after an admin gave them Premium.
/// It is private: it only appears for the account owner and is never part of any public profile.
class PremiumMemberCard extends StatelessWidget {
  const PremiumMemberCard({super.key, required this.premium});
  final MyPremium premium;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final ends = premium.expiresAt;
    return Semantics(
      container: true,
      label: 'Premium member. Fast-Track access included. Membership ${premium.durationLabel}.',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.gold.withValues(alpha: 0.45)),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.goldSoft, c.surface]),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(14)),
                  child: Center(child: CrownIcon(color: c.paper, size: 24)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PREMIUM MEMBER',
                        style: t.labelLarge?.copyWith(color: c.gold, letterSpacing: 1.6, fontWeight: FontWeight.w700),
                      ),
                      Text('FastTrack access included', style: t.titleMedium),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Line(label: 'Membership', value: premium.durationLabel),
            const _Line(label: 'Status', value: 'Active', good: true),
            if (!premium.lifetime && ends != null) _Line(label: 'Expires', value: DateFormat('d MMM yyyy').format(ends)),
            if (premium.lifetime) const _Line(label: 'Expires', value: 'Never'),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.good = false});
  final String label, value;
  final bool good;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          SizedBox(
            width: 104,
            child: Text(label, style: TextStyle(color: c.muted, fontSize: 14)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: good ? c.ok : c.ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small crown drawn as a shape (the icon set has none), so it looks the same on every phone.
class CrownIcon extends StatelessWidget {
  const CrownIcon({super.key, required this.color, this.size = 24});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _CrownPainter(color)),
  );
}

class _CrownPainter extends CustomPainter {
  _CrownPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final path = Path()
      ..moveTo(w * 0.08, h * 0.78)
      ..lineTo(w * 0.04, h * 0.28)
      ..lineTo(w * 0.30, h * 0.50)
      ..lineTo(w * 0.50, h * 0.14)
      ..lineTo(w * 0.70, h * 0.50)
      ..lineTo(w * 0.96, h * 0.28)
      ..lineTo(w * 0.92, h * 0.78)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.84, w * 0.84, h * 0.10), Radius.circular(h * 0.05)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_CrownPainter old) => old.color != color;
}
