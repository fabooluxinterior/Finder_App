import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../profile_builder/choice_sheet.dart' show TagChip;

/// Lowest and highest age in Discovery preferences. 80 means "80+".
const ageMin = 18;
const ageMax = 80;

/// Easy age range: two big From / To cards with − and + buttons, a slider with large handles for quick moves, and
/// quick picks. Tap a card to choose which end the slider and buttons change.
class AgeRangePicker extends StatefulWidget {
  const AgeRangePicker({super.key, required this.values, required this.onChanged});
  final RangeValues values;
  final ValueChanged<RangeValues> onChanged;

  @override
  State<AgeRangePicker> createState() => _AgeRangePickerState();
}

class _AgeRangePickerState extends State<AgeRangePicker> {
  /// 0 = From, 1 = To.
  int _end = 0;

  static const _quick = [(18, 25), (25, 30), (30, 35), (35, 45), (45, 80)];

  int get _from => widget.values.start.round();
  int get _to => widget.values.end.round();

  String _label(int v) => v >= ageMax ? '80+' : '$v';

  void _set(int from, int to) {
    from = from.clamp(ageMin, ageMax);
    to = to.clamp(ageMin, ageMax);
    if (from > to) {
      // Moving one end past the other drags the other along.
      if (_end == 0) {
        to = from;
      } else {
        from = to;
      }
    }
    HapticFeedback.selectionClick();
    widget.onChanged(RangeValues(from.toDouble(), to.toDouble()));
  }

  void _step(int end, int d) {
    setState(() => _end = end);
    end == 0 ? _set(_from + d, _to) : _set(_from, _to + d);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _AgeCard(
                label: 'From',
                value: _label(_from),
                active: _end == 0,
                onSelect: () => setState(() => _end = 0),
                onMinus: _from > ageMin ? () => _step(0, -1) : null,
                onPlus: _from < _to || _from < ageMax ? () => _step(0, 1) : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _AgeCard(
                label: 'To',
                value: _label(_to),
                active: _end == 1,
                onSelect: () => setState(() => _end = 1),
                onMinus: _to > ageMin ? () => _step(1, -1) : null,
                onPlus: _to < ageMax ? () => _step(1, 1) : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 6,
            activeTrackColor: c.accent,
            inactiveTrackColor: c.hair,
            rangeThumbShape: const RoundRangeSliderThumbShape(enabledThumbRadius: 14, elevation: 2),
            thumbColor: c.surface,
            overlayColor: c.accent.withValues(alpha: 0.12),
          ),
          child: RangeSlider(
            values: widget.values,
            min: ageMin.toDouble(),
            max: ageMax.toDouble(),
            divisions: ageMax - ageMin,
            labels: RangeLabels(_label(_from), _label(_to)),
            onChanged: (v) {
              final a = v.start.round(), b = v.end.round();
              _end = a != _from ? 0 : 1;
              widget.onChanged(RangeValues(a.toDouble(), b.toDouble()));
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final l in const ['18', '30', '50', '80+'])
                Text(
                  l,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.muted),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (a, b) in _quick)
              TagChip(label: b >= ageMax ? '$a+' : '$a–$b', selected: _from == a && _to == b, onTap: () => _set(a, b)),
          ],
        ),
      ],
    );
  }
}

class _AgeCard extends StatelessWidget {
  const _AgeCard({
    required this.label,
    required this.value,
    required this.active,
    required this.onSelect,
    required this.onMinus,
    required this.onPlus,
  });
  final String label;
  final String value;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    Widget button(IconData icon, VoidCallback? onTap, String semantic) => Pressable(
      onTap: onTap,
      semanticLabel: semantic,
      child: Container(
        width: 44,
        height: 36,
        decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(99)),
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: onTap == null ? c.muted.withValues(alpha: 0.4) : c.ink),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onSelect,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        curve: Motion.easeOut,
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: active ? c.accent : c.hair, width: active ? 1.5 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.muted),
            ),
            Text(
              value,
              style: TextStyle(fontSize: 44, height: 1.05, fontWeight: FontWeight.w600, letterSpacing: -1.5, color: c.ink),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                button(PhosphorIconsBold.minus, onMinus, 'Lower $label'),
                button(PhosphorIconsBold.plus, onPlus, 'Raise $label'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
