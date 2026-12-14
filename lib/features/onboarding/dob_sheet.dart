import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'dob.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

int daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// Day / Month / Year wheels with a live age line. Nothing under 18 can be chosen: the wheels clamp to
/// [latestAdultDob]. The server enforces the same rule.
Future<DateTime?> showDobSheet(BuildContext context, {DateTime? initial, DateTime? today}) {
  final last = latestAdultDob(today);
  final first = DateTime((today ?? DateTime.now()).year - 100);
  final start = initial ?? DateTime(last.year - 6, last.month, 1);
  return showModalBottomSheet<DateTime>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => DobWheelSheet(initial: start.isAfter(last) ? last : start, first: first, last: last, today: today),
  );
}

class DobWheelSheet extends StatefulWidget {
  const DobWheelSheet({super.key, required this.initial, required this.first, required this.last, this.today});
  final DateTime initial, first, last;
  final DateTime? today;

  @override
  State<DobWheelSheet> createState() => _DobWheelSheetState();
}

class _DobWheelSheetState extends State<DobWheelSheet> {
  late int _y = widget.initial.year, _m = widget.initial.month, _d = widget.initial.day;
  late final _dayCtl = FixedExtentScrollController(initialItem: _d - 1);
  late final _monthCtl = FixedExtentScrollController(initialItem: _m - 1);
  late final _yearCtl = FixedExtentScrollController(initialItem: widget.last.year - _y);

  /// The date the wheels currently describe, pulled back inside the allowed range.
  DateTime get _value {
    var d = DateTime(_y, _m, _d.clamp(1, daysInMonth(_y, _m)));
    if (d.isAfter(widget.last)) d = widget.last;
    if (d.isBefore(widget.first)) d = widget.first;
    return d;
  }

  /// If the wheels point past the last allowed date, glide back to it.
  void _settle() {
    final v = _value;
    if (v.year != _y || v.month != _m || v.day != _d) {
      _y = v.year;
      _m = v.month;
      _d = v.day;
      _yearCtl.animateToItem(widget.last.year - _y, duration: Motion.of(context, Motion.medium), curve: Motion.easeOut);
      _monthCtl.animateToItem(_m - 1, duration: Motion.of(context, Motion.medium), curve: Motion.easeOut);
      _dayCtl.animateToItem(_d - 1, duration: Motion.of(context, Motion.medium), curve: Motion.easeOut);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _dayCtl.dispose();
    _monthCtl.dispose();
    _yearCtl.dispose();
    super.dispose();
  }

  Widget _wheel(
    FixedExtentScrollController ctl,
    int count,
    String Function(int) label,
    ValueChanged<int> onPick, {
    int flex = 1,
  }) {
    final c = context.fc;
    return Expanded(
      flex: flex,
      child: ListWheelScrollView.useDelegate(
        controller: ctl,
        itemExtent: 44,
        diameterRatio: 1.8,
        perspective: 0.003,
        physics: const FixedExtentScrollPhysics(),
        onSelectedItemChanged: (i) {
          HapticFeedback.selectionClick();
          onPick(i);
          _settle();
        },
        childDelegate: ListWheelChildBuilderDelegate(
          childCount: count,
          builder: (_, i) => Center(
            child: Text(
              label(i),
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: c.ink),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final v = _value;
    final years = widget.last.year - widget.first.year + 1;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(99)),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Date of birth',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: c.ink),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 176,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    height: 44,
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(14)),
                  ),
                  Row(
                    children: [
                      _wheel(_dayCtl, 31, (i) => '${i + 1}', (i) => _d = i + 1),
                      _wheel(_monthCtl, 12, (i) => _months[i], (i) => _m = i + 1, flex: 2),
                      _wheel(_yearCtl, years, (i) => '${widget.last.year - i}', (i) => _y = widget.last.year - i),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: Text(
                'You’re ${ageOn(v, widget.today)} · others see your age only',
                style: TextStyle(fontSize: 14, color: c.muted),
              ),
            ),
            const SizedBox(height: 14),
            PillButton(label: 'Done', onTap: () => Navigator.pop(context, v)),
          ],
        ),
      ),
    );
  }
}
