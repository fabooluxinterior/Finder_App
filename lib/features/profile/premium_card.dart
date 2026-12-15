import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../models/access.dart';

/// A small gold crown beside the person's name on their own You screen (private: never on a public profile). Tapping it
/// opens the details. Fixed size: the icon is drawn square and is never stretched, whatever the row around it does.
class PremiumChip extends StatelessWidget {
  const PremiumChip({super.key, required this.premium});
  final MyPremium premium;

  static const _circle = 22.0;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Semantics(
      button: true,
      label: 'Premium member. Show details.',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showPremiumDetails(context, premium),
        // A wider touch area than the 22 px circle, so it is easy to hit without making the circle bigger.
        child: SizedBox(
          width: 34,
          height: 26, // the same height as the name beside it: the row never grows
          child: Center(
            child: Container(
              width: _circle,
              height: _circle,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.goldSoft,
                border: Border.all(color: c.gold.withValues(alpha: 0.55)),
              ),
              child: Center(child: CrownIcon(color: c.gold, size: 13)),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Premium details sheet: what the membership is, how long it lasts and when it ends.
Future<void> showPremiumDetails(BuildContext context, MyPremium premium) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.fc.surface,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (_) => _PremiumSheet(premium: premium),
  );
}

class _PremiumSheet extends StatelessWidget {
  const _PremiumSheet({required this.premium});
  final MyPremium premium;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final ends = premium.expiresAt;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(99)),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(15)),
                  child: Center(child: CrownIcon(color: c.paper, size: 26)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Premium member', style: t.titleLarge),
                      const SizedBox(height: 2),
                      Text(
                        'Chat and requests included',
                        style: TextStyle(color: c.muted, fontSize: 14, height: 20 / 14),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _Line(label: 'Membership', value: premium.durationLabel),
            const _Line(label: 'Status', value: 'Active', good: true),
            _Line(label: 'Expires', value: premium.lifetime || ends == null ? 'Never' : DateFormat('d MMM yyyy').format(ends)),
            const SizedBox(height: 14),
            Text(
              'Only you can see this. It never appears on your public profile.',
              style: TextStyle(color: c.muted, fontSize: 12.5, height: 18 / 12.5),
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.ink, foregroundColor: c.paper, shape: const StadiumBorder()),
                onPressed: () => Navigator.pop(context),
                child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              ),
            ),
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.hair)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: c.muted, fontSize: 15, height: 20 / 15),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: TextStyle(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w600, color: good ? c.ok : c.ink),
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
