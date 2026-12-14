import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/plans.dart';
import '../../providers.dart';
import '../paywall/paywall_sheet.dart';
import '../profile_builder/choice_sheet.dart' show TagChip;
import 'feature_gate.dart';

/// The District Spotlight mark: a location pin with two broadcast arcs. Drawn in code, in the colour it is given.
class SpotlightIcon extends StatelessWidget {
  const SpotlightIcon({super.key, this.size = 22, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _SpotlightPainter(color));
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final pin = Path()
      ..moveTo(12, 21.2)
      ..cubicTo(8.4, 17.8, 5.8, 15, 5.8, 11.8)
      ..arcTo(Rect.fromCircle(center: const Offset(12, 11.8), radius: 6.2), math.pi, math.pi, false)
      ..cubicTo(18.2, 15, 15.6, 17.8, 12, 21.2)
      ..close();
    final hole = Path()..addOval(Rect.fromCircle(center: const Offset(12, 11.6), radius: 2.3));
    canvas.drawPath(Path.combine(PathOperation.difference, pin, hole), Paint()..color = color);
    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    const center = Offset(12, 11.6);
    canvas.drawArc(Rect.fromCircle(center: center, radius: 9.5), 194.6 * math.pi / 180, 35.7 * math.pi / 180, false, arc);
    canvas.drawArc(Rect.fromCircle(center: center, radius: 9.5), -50.3 * math.pi / 180, 35.7 * math.pi / 180, false, arc);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SpotlightPainter old) => old.color != color;
}

/// The round button at the top right of Discover. Shown only once a district is live.
class SpotlightButton extends StatelessWidget {
  const SpotlightButton({super.key, required this.onTap, this.active = false});
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Pressable(
      onTap: onTap,
      semanticLabel: 'District Spotlight',
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: c.accentSoft,
          shape: BoxShape.circle,
          border: active ? Border.all(color: c.accent, width: 1.5) : null,
        ),
        alignment: Alignment.center,
        child: SpotlightIcon(color: c.accent),
      ),
    );
  }
}

Future<T?> _showSheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black.withValues(alpha: 0.32),
  sheetAnimationStyle: AnimationStyle(
    duration: Motion.of(context, Motion.sheet),
    reverseDuration: Motion.of(context, Motion.medium),
    curve: Motion.drawer,
  ),
  builder: (_) => child,
);

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 22 + MediaQuery.paddingOf(context).bottom * 0.5),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(36)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 5,
              decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(9)),
            ),
          ),
          const SizedBox(height: 18),
          ...children,
        ],
      ),
    );
  }
}

/// Free: 25 swipes used. Resets at midnight, or go unlimited with a plan.
Future<void> showDailyLimitSheet(BuildContext context) => _showSheet<void>(context, const _DailyLimit());

class _DailyLimit extends StatelessWidget {
  const _DailyLimit();

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return _SheetFrame(
      children: [
        Text('You’re out of swipes today', style: t.headlineSmall),
        const SizedBox(height: 6),
        Text(
          'Free includes $freeSwipesPerDay swipes a day. They reset at midnight, or go unlimited with Vouby Peek.',
          style: t.bodySmall?.copyWith(color: c.muted),
        ),
        const SizedBox(height: 16),
        PillButton(
          label: 'See plans',
          onTap: () {
            Navigator.pop(context);
            showPaywall(context, reason: PaywallReason.swipes);
          },
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Maybe later', style: t.labelLarge?.copyWith(color: c.ink2)),
        ),
      ],
    );
  }
}

/// District Spotlight: 30 minutes at the front of the deck for people in a district. Reached only when a district is live.
Future<void> showDistrictSpotlightSheet(BuildContext context) => _showSheet<void>(context, const _SpotlightSheet());

class _SpotlightSheet extends ConsumerStatefulWidget {
  const _SpotlightSheet();

  @override
  ConsumerState<_SpotlightSheet> createState() => _SpotlightSheetState();
}

class _SpotlightSheetState extends ConsumerState<_SpotlightSheet> {
  String? _district;
  bool _busy = false;

  Future<void> _start(String district) async {
    setState(() => _busy = true);
    try {
      await ref.read(backendProvider).activateSpotlight(district);
      ref.invalidate(featureGateProvider);
      ref.invalidate(feedProvider);
      if (!mounted) return;
      Navigator.pop(context);
      showSnack(context, 'Spotlight is on in $district for 30 minutes', icon: PhosphorIconsFill.mapPin);
    } on AppException catch (e) {
      if (mounted) showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final gate = featureGate(ref);
    final s = gate.spotlight;
    final me = ref.watch(myProfileProvider).value;
    final districts = s.liveDistricts;
    final district = _district ?? (districts.contains(me?.city) ? me!.city : (districts.isEmpty ? null : districts.first));
    final running = s.isActive(DateTime.now());
    final minsLeft = running ? s.activeUntil!.difference(DateTime.now()).inMinutes + 1 : 0;

    String status;
    if (running) {
      status = 'Running in ${s.activeDistrict ?? 'your district'} · $minsLeft min left';
    } else if (!gate.hasPeek) {
      status = 'Included with Vouby Peek (2 a month) and Vouby Spotlight (4 a month).';
    } else {
      status = '${s.left} of ${s.monthlyLimit} left this month';
    }

    return _SheetFrame(
      children: [
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: SpotlightIcon(size: 24, color: c.accent),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text('District Spotlight', style: t.headlineSmall)),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Show up first in the deck for people in a district. It runs for 30 minutes.',
          style: t.bodyMedium?.copyWith(color: c.ink2),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final d in districts) TagChip(label: d, selected: d == district, onTap: () => setState(() => _district = d)),
          ],
        ),
        const SizedBox(height: 14),
        Text(status, style: t.bodySmall?.copyWith(color: c.muted)),
        const SizedBox(height: 16),
        if (!gate.hasPeek)
          PillButton(
            label: 'See plans',
            onTap: () {
              Navigator.pop(context);
              showPaywall(context, reason: PaywallReason.spotlight);
            },
          )
        else
          PillButton(
            label: running ? 'Spotlight is running' : (s.left == 0 ? 'No Spotlights left this month' : 'Start Spotlight'),
            busy: _busy,
            onTap: running || s.left == 0 || district == null ? null : () => _start(district),
          ),
      ],
    );
  }
}
