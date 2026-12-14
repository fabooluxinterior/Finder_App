import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

const heightMinCm = 120;
const heightMaxCm = 230;

/// "168 cm" -> 5′6″.
String feetInches(int cm) {
  final totalIn = (cm / 2.54).round();
  return '${totalIn ~/ 12}′${totalIn % 12}″';
}

/// Quick picks around the current value, always inside the allowed range.
List<int> heightQuickPicks(int cm) {
  final base = [150, 160, 170, 180, 190];
  final near = base.reduce((a, b) => (a - cm).abs() <= (b - cm).abs() ? a : b);
  // Replace the closest preset with the user's own value so the chips always include "where I am".
  return ([...base.where((v) => v != near), cm]..sort()).toList();
}

/// Big readout, sliding ruler, −/+ buttons, cm / ft switch and quick picks. Reports every change through
/// [onChanged]; the value is always whole centimetres.
class HeightRuler extends StatefulWidget {
  const HeightRuler({super.key, required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<HeightRuler> createState() => _HeightRulerState();
}

class _HeightRulerState extends State<HeightRuler> {
  static const pxPerCm = 9.0;
  late double _cm = widget.value.toDouble();
  bool _feet = false;
  int _last = 0;

  @override
  void initState() {
    super.initState();
    _last = widget.value;
  }

  void _setCm(double v, {bool snap = false}) {
    final clamped = v.clamp(heightMinCm.toDouble(), heightMaxCm.toDouble());
    setState(() => _cm = snap ? clamped.roundToDouble() : clamped);
    final r = clamped.round();
    if (r != _last) {
      _last = r;
      HapticFeedback.selectionClick();
      widget.onChanged(r);
    }
  }

  void _step(int d) => _setCm(_cm.roundToDouble() + d, snap: true);

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final cm = _cm.round();
    Widget stepButton(IconData icon, int d, String label) => Pressable(
      onTap: () => _step(d),
      semanticLabel: label,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: c.surface,
          shape: BoxShape.circle,
          border: Border.all(color: c.hair),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 20, color: c.ink),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              _feet ? feetInches(cm) : '$cm',
              style: TextStyle(fontSize: 64, height: 1, fontWeight: FontWeight.w600, letterSpacing: -2.5, color: c.ink),
            ),
            if (!_feet)
              Text(
                ' cm',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500, color: c.muted),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(_feet ? '$cm cm' : feetInches(cm), style: TextStyle(fontSize: 15, color: c.muted)),
        const SizedBox(height: 14),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => _setCm(_cm - d.delta.dx / pxPerCm),
          onHorizontalDragEnd: (_) => _setCm(_cm, snap: true),
          child: SizedBox(
            height: 84,
            width: double.infinity,
            child: CustomPaint(
              painter: _RulerPainter(cm: _cm, pxPerCm: pxPerCm, ink: c.ink, muted: c.muted, hair: c.hair, accent: c.accent),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            stepButton(PhosphorIconsBold.minus, -1, 'One centimetre shorter'),
            const SizedBox(width: 20),
            _UnitSwitch(feet: _feet, onChanged: (v) => setState(() => _feet = v)),
            const SizedBox(width: 20),
            stepButton(PhosphorIconsBold.plus, 1, 'One centimetre taller'),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in heightQuickPicks(cm))
              Pressable(
                onTap: () => _setCm(v.toDouble(), snap: true),
                semanticLabel: '$v centimetres',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: v == cm ? c.accentSoft : c.surface,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: v == cm ? c.accent : c.hair),
                  ),
                  child: Text(
                    '$v',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: v == cm ? c.accentText : c.ink2),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _UnitSwitch extends StatelessWidget {
  const _UnitSwitch({required this.feet, required this.onChanged});
  final bool feet;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    Widget seg(String label, bool on, VoidCallback tap) => Pressable(
      onTap: tap,
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(color: on ? c.ink : Colors.transparent, borderRadius: BorderRadius.circular(99)),
        child: Text(
          label,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? c.paper : c.muted),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: c.hair),
      ),
      child: Row(children: [seg('cm', !feet, () => onChanged(false)), seg('ft', feet, () => onChanged(true))]),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.cm,
    required this.pxPerCm,
    required this.ink,
    required this.muted,
    required this.hair,
    required this.accent,
  });
  final double cm;
  final double pxPerCm;
  final Color ink, muted, hair, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.width / 2;
    final half = (mid / pxPerCm).ceil() + 1;
    final lo = math.max(heightMinCm, (cm - half).floor());
    final hi = math.min(heightMaxCm, (cm + half).ceil());
    final tick = Paint()..strokeCap = StrokeCap.round;
    for (var v = lo; v <= hi; v++) {
      final x = mid + (v - cm) * pxPerCm;
      final tenth = v % 10 == 0, fifth = v % 5 == 0;
      final len = tenth ? 34.0 : (fifth ? 24.0 : 14.0);
      tick
        ..color = tenth ? ink : (fifth ? muted : hair)
        ..strokeWidth = tenth ? 2 : 1.5;
      canvas.drawLine(Offset(x, 10), Offset(x, 10 + len), tick);
      if (tenth) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$v',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: muted),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 50));
      }
    }
    // Centre needle.
    final needle = Paint()
      ..color = accent
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(mid, 2), Offset(mid, 56), needle);
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.cm != cm || o.ink != ink || o.accent != accent;
}
