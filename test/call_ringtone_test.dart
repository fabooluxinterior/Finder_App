import 'dart:async';

import 'package:finder_app/core/call_ringer.dart';
import 'package:finder_app/core/ringtones.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/profile/call_ringtone_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSink implements RingtoneSink {
  final log = <String>[];
  Completer<void>? startGate;
  @override
  Future<void> start(String source) async {
    log.add('start:$source');
    await startGate?.future;
  }

  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> dispose() async => log.add('dispose');
}

const _two = [
  Ringtone(id: 'hopscotch', name: 'Hopscotch', description: 'Fast, bouncy marimba', file: 'hopscotch.mp3'),
  Ringtone(id: 'next', name: 'Next', description: 'A later tone', file: 'next.mp3'),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('catalog', () {
    test('Hopscotch is the default, and unknown or empty ids fall back to it', () {
      expect(kDefaultRingtone, 'hopscotch');
      expect(ringtoneById(null).id, 'hopscotch');
      expect(ringtoneById('').id, 'hopscotch');
      expect(ringtoneById('removed-tone').id, 'hopscotch');
      expect(ringtoneById('next', catalog: _two).id, 'next');
      expect(ringtoneById('gone', catalog: _two).id, 'hopscotch');
      expect(kRingtones.first.source, 'ringtones/hopscotch.mp3');
    });

    test('every catalog id is unique and lowercase', () {
      final ids = kRingtones.map((r) => r.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final id in ids) {
        expect(id, id.toLowerCase());
      }
    });

    test('the choice is saved, survives a restart and an unknown saved id falls back', () async {
      final a = ProviderContainer();
      addTearDown(a.dispose);
      expect(a.read(callRingtoneProvider).id, 'hopscotch');
      await a.read(callRingtoneProvider.notifier).set(kRingtones.first);
      expect((await SharedPreferences.getInstance()).getString(callRingtonePrefKey), 'hopscotch');

      SharedPreferences.setMockInitialValues({callRingtonePrefKey: 'hopscotch'});
      final b = ProviderContainer();
      addTearDown(b.dispose);
      expect((await b.read(callRingtoneProvider.notifier).load()).id, 'hopscotch');

      SharedPreferences.setMockInitialValues({callRingtonePrefKey: 'deleted-long-ago'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(callRingtoneProvider.notifier).load()).id, 'hopscotch');
    });
  });

  group('CallRinger', () {
    test('starts once, loops the chosen tone, stops, and is safe to call repeatedly', () async {
      final sink = FakeSink();
      final r = CallRinger(sink: sink, haptics: false);
      await r.start(kRingtones.first);
      await r.start(kRingtones.first); // already ringing: no second player
      expect(r.ringing, isTrue);
      expect(sink.log, ['start:ringtones/hopscotch.mp3']);
      await r.stop();
      await r.stop();
      expect(r.ringing, isFalse);
      expect(sink.log, ['start:ringtones/hopscotch.mp3', 'stop']);
      await r.start(kRingtones.first); // the next call rings again
      expect(sink.log.last, 'start:ringtones/hopscotch.mp3');
      await r.dispose();
      expect(sink.log.takeLast(2), ['stop', 'dispose']);
    });

    test('stopped while the sound is still starting: nothing is left playing', () async {
      final sink = FakeSink()..startGate = Completer<void>();
      final r = CallRinger(sink: sink, haptics: false);
      final starting = r.start(kRingtones.first);
      await Future<void>.delayed(Duration.zero);
      await r.stop();
      sink.startGate!.complete();
      await starting;
      expect(r.ringing, isFalse);
      expect(sink.log.where((e) => e == 'stop').length, greaterThanOrEqualTo(2));
    });

    test('a sound failure never throws into the call', () async {
      final r = CallRinger(sink: _Broken(), haptics: false);
      await r.start(kRingtones.first);
      await r.stop();
      await r.dispose();
    });
  });

  group('CallRingtoneScreen', () {
    Widget host(FakeSink sink, {List<Ringtone> catalog = _two}) => ProviderScope(
      overrides: [ringtonePreviewSinkProvider.overrideWithValue(sink)],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: CallRingtoneScreen(catalog: catalog),
      ),
    );

    testWidgets('lists the tones, plays a preview, switches, and choosing saves', (tester) async {
      final sink = FakeSink();
      await tester.pumpWidget(host(sink));
      await tester.pumpAndSettle();
      expect(find.text('Call ringtone'), findsOneWidget);
      expect(find.text('Hopscotch'), findsOneWidget);
      expect(find.text('More tones coming soon'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('play-hopscotch')));
      await tester.pump();
      expect(sink.log, contains('start:ringtones/hopscotch.mp3'));
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('play-hopscotch'))); // second tap pauses
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tone-next')));
      await tester.pump();
      expect((await SharedPreferences.getInstance()).getString(callRingtonePrefKey), 'next');
      expect(sink.log.last, 'start:ringtones/next.mp3'); // choosing also plays it
      await tester.pumpWidget(const SizedBox());
      expect(sink.log.last, 'stop'); // leaving the screen stops the preview
    });
  });
}

class _Broken implements RingtoneSink {
  @override
  Future<void> start(String source) async => throw StateError('no audio');
  @override
  Future<void> stop() async => throw StateError('no audio');
  @override
  Future<void> dispose() async => throw StateError('no audio');
}

extension on List<String> {
  List<String> takeLast(int n) => sublist(length - n);
}
