import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/call_ringer.dart';
import '../../core/phosphor.dart';
import '../../core/ringtones.dart';
import '../../core/theme.dart';

/// You → Call ringtone: the tone that rings when someone calls you inside Vouby. Tap the round button to hear a tone, tap a
/// row to choose it. New tones appear here by adding one line to `kRingtones` (see lib/core/ringtones.dart).
class CallRingtoneScreen extends ConsumerStatefulWidget {
  const CallRingtoneScreen({super.key, this.catalog = kRingtones});
  final List<Ringtone> catalog;

  @override
  ConsumerState<CallRingtoneScreen> createState() => _CallRingtoneScreenState();
}

class _CallRingtoneScreenState extends ConsumerState<CallRingtoneScreen> {
  late final RingtoneSink _sink = ref.read(ringtonePreviewSinkProvider);
  String? _playing;

  Future<void> _toggle(Ringtone r) async {
    if (_playing == r.id) {
      await _stop();
      return;
    }
    setState(() => _playing = r.id);
    try {
      await _sink.stop();
      await _sink.start(r.source);
    } catch (_) {
      if (mounted) setState(() => _playing = null);
    }
  }

  Future<void> _stop() async {
    if (mounted) setState(() => _playing = null);
    try {
      await _sink.stop();
    } catch (_) {}
  }

  Future<void> _choose(Ringtone r) async {
    await ref.read(callRingtoneProvider.notifier).set(r);
    await _toggle(r);
  }

  @override
  void dispose() {
    unawaited(_sink.stop().then((_) {}, onError: (_) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final chosen = ref.watch(callRingtoneProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Call ringtone')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Text(
            'This rings when someone calls you in Vouby. Tap a tone to hear it.',
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 14),
          for (final r in widget.catalog)
            _ToneRow(
              key: ValueKey('tone-${r.id}'),
              tone: r,
              selected: r.id == chosen.id,
              playing: r.id == _playing,
              onPlay: () => _toggle(r),
              onChoose: () => _choose(r),
            ),
          const SizedBox(height: 12),
          Center(
            child: Text('More tones coming soon', style: t.bodySmall?.copyWith(color: c.muted)),
          ),
        ],
      ),
    );
  }
}

class _ToneRow extends StatelessWidget {
  const _ToneRow({
    super.key,
    required this.tone,
    required this.selected,
    required this.playing,
    required this.onPlay,
    required this.onChoose,
  });
  final Ringtone tone;
  final bool selected;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? c.surface : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: selected ? c.hair : Colors.transparent),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onChoose,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: playing ? 'Pause ${tone.name}' : 'Play ${tone.name}',
                  child: GestureDetector(
                    key: ValueKey('play-${tone.id}'),
                    onTap: onPlay,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: playing ? c.accent : c.surface,
                        border: Border.all(color: playing ? c.accent : c.hair),
                      ),
                      child: Icon(
                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: playing ? c.paper : c.ink,
                        size: 26,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tone.name, style: t.titleMedium),
                      Text(tone.description, style: t.bodySmall?.copyWith(color: c.muted)),
                    ],
                  ),
                ),
                if (playing) ...[_Bars(color: c.accent), const SizedBox(width: 12)],
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? c.accent : Colors.transparent,
                    border: Border.all(color: selected ? c.accent : c.hair, width: 2),
                  ),
                  child: selected ? Icon(Icons.check_rounded, size: 15, color: c.paper) : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The little moving bars shown while a tone plays.
class _Bars extends StatefulWidget {
  const _Bars({required this.color});
  final Color color;

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 24,
      height: 22,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var i = 0; i < 4; i++)
              Container(
                width: 3,
                height: 5 + 15 * (0.5 + 0.5 * _wave((_c.value + i * 0.18) % 1)),
                decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
              ),
          ],
        ),
      ),
    );
  }

  double _wave(double x) => 1 - (2 * x - 1).abs();
}

/// The subtitle of the settings row.
String ringtoneLabel(Ringtone r) => r.name;

/// Used by the settings row icon.
const callRingtoneIcon = PhosphorIconsRegular.bell;
