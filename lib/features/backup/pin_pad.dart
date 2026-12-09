import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

/// Six dots and a number pad. [onComplete] gets the six digits; return false to shake and clear (wrong or mismatched PIN).
class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.onComplete, this.compact = false});
  final Future<bool> Function(String pin) onComplete;
  final bool compact;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> with SingleTickerProviderStateMixin {
  String _v = '';
  bool _busy = false;
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  Future<void> _tap(String k) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    if (k == '<') {
      if (_v.isNotEmpty) setState(() => _v = _v.substring(0, _v.length - 1));
      return;
    }
    if (_v.length >= 6) return;
    setState(() => _v += k);
    if (_v.length < 6) return;
    _busy = true;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final ok = await widget.onComplete(_v);
    if (!mounted) return;
    _busy = false;
    if (!ok) {
      HapticFeedback.mediumImpact();
      _shake.forward(from: 0);
      setState(() => _v = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final size = widget.compact ? 62.0 : 76.0;
    Widget key(String k) {
      if (k.isEmpty) return SizedBox(width: size, height: size);
      return Semantics(
        button: true,
        label: k == '<' ? 'Delete' : k,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _tap(k),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: k == '<' ? null : c.surface,
              border: k == '<' ? null : Border.all(color: c.hair),
            ),
            alignment: Alignment.center,
            child: k == '<'
                ? Icon(Icons.backspace_outlined, size: 26, color: c.ink)
                : Text(
                    k,
                    style: TextStyle(fontSize: widget.compact ? 26 : 30, fontWeight: FontWeight.w500, color: c.ink),
                  ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedBuilder(
          animation: _shake,
          builder: (_, child) => Transform.translate(offset: Offset(_shakeX(_shake.value), 0), child: child),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 6; i++)
                Container(
                  width: 16,
                  height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _v.length ? c.ink : null,
                    border: Border.all(color: c.ink, width: 2),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: widget.compact ? 18 : 28),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
          ['', '0', '<'],
        ])
          Padding(
            padding: EdgeInsets.only(bottom: widget.compact ? 10 : 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(width: 22), key(row[i])],
              ],
            ),
          ),
      ],
    );
  }

  static double _shakeX(double t) => 10 * (1 - t) * math.sin(t * 25);
}
