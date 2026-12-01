import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/chat/call_log_bubble.dart';
import 'package:finder_app/models/call_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _at = DateTime(2026, 12, 1, 11, 4);

CallLog _c(String state, {required bool out, int? talk}) => CallLog(
  id: 'x',
  outgoing: out,
  state: state,
  createdAt: _at,
  answeredAt: talk == null ? null : _at.add(const Duration(seconds: 4)),
  endedAt: _at.add(Duration(seconds: 4 + (talk ?? 30))),
);

Future<int> _pump(WidgetTester t, CallLog call, {Brightness mode = Brightness.dark, VoidCallback? onTap}) async {
  await t.binding.setSurfaceSize(const Size(390, 300));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(mode),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: CallLogBubble(call: call, onTap: onTap ?? () {}),
        ),
      ),
    ),
  );
  return 0;
}

Color? _discColor(WidgetTester t) {
  final disc = t.widget<Container>(find.ancestor(of: find.byIcon(Icons.call_outlined), matching: find.byType(Container)).first);
  return (disc.decoration! as BoxDecoration).color;
}

Color? _iconColor(WidgetTester t, IconData icon) => t.widget<Icon>(find.byIcon(icon)).color;

void main() {
  FinderColors c(WidgetTester t) => Theme.of(t.element(find.byType(CallLogBubble))).extension<FinderColors>()!;

  testWidgets('outgoing answered: right side, sent colour, duration, green arrow, neutral icon', (t) async {
    await _pump(t, _c('ended', out: true, talk: 272));
    final fc = c(t);
    expect(find.text('Voice call'), findsOneWidget);
    expect(find.text('4:32'), findsOneWidget);
    expect(find.text('11:04 AM'), findsOneWidget);
    expect(_iconColor(t, Icons.north_east_rounded), fc.ok);
    expect(_iconColor(t, Icons.call_outlined), fc.ink);
    expect(_discColor(t), isNot(fc.accentSoft));
    final box = t.getRect(find.byType(Material).last);
    expect(box.width, 250);
    expect(box.right, closeTo(390 - 12, 0.5), reason: 'outgoing is on the right');
    expect(t.widget<Material>(find.byType(Material).last).color, fc.sentBubble);
    final r = t.widget<Material>(find.byType(Material).last).borderRadius! as BorderRadius;
    expect((r.topLeft.x, r.topRight.x, r.bottomRight.x, r.bottomLeft.x), (16, 16, 4, 16));
  });

  testWidgets('answered over an hour shows h:mm:ss', (t) async {
    await _pump(t, _c('ended', out: true, talk: 3735));
    expect(find.text('1:02:15'), findsOneWidget);
  });

  testWidgets('outgoing no answer: grey arrow, neutral icon', (t) async {
    await _pump(t, _c('missed', out: true));
    expect(find.text('No answer'), findsOneWidget);
    expect(find.text('Voice call'), findsOneWidget);
    expect(_iconColor(t, Icons.north_east_rounded), c(t).ink3);
    expect(_discColor(t), isNot(c(t).accentSoft));
  });

  testWidgets('outgoing cancelled: grey arrow', (t) async {
    await _pump(t, _c('cancelled', out: true));
    expect(find.text('Cancelled'), findsOneWidget);
    expect(_iconColor(t, Icons.north_east_rounded), c(t).ink3);
  });

  testWidgets('outgoing declined: accent cross but a neutral icon disc', (t) async {
    await _pump(t, _c('declined', out: true));
    expect(find.text('Declined'), findsOneWidget);
    expect(_iconColor(t, Icons.close_rounded), c(t).accent);
    expect(_discColor(t), isNot(c(t).accentSoft));
    expect(_iconColor(t, Icons.call_outlined), c(t).ink);
  });

  testWidgets('incoming answered: left side, surface colour, green incoming arrow, neutral icon', (t) async {
    await _pump(t, _c('ended', out: false, talk: 527));
    expect(find.text('8:47'), findsOneWidget);
    expect(_iconColor(t, Icons.south_west_rounded), c(t).ok);
    final m = t.widget<Material>(find.byType(Material).last);
    expect(m.color, c(t).surface);
    final box = t.getRect(find.byType(Material).last);
    expect(box.left, closeTo(12, 0.5), reason: 'incoming is on the left');
    final r = m.borderRadius! as BorderRadius;
    expect((r.topLeft.x, r.topRight.x, r.bottomRight.x, r.bottomLeft.x), (16, 16, 16, 4));
  });

  testWidgets('incoming missed: "Missed voice call", accent icon on the accent tint, tap to call back', (t) async {
    await _pump(t, _c('missed', out: false));
    expect(find.text('Missed voice call'), findsOneWidget);
    expect(find.text('Tap to call back'), findsOneWidget);
    expect(_iconColor(t, Icons.call_missed_rounded), c(t).accent);
    expect(_discColor(t), c(t).accentSoft);
    expect(_iconColor(t, Icons.call_outlined), c(t).accent);
  });

  testWidgets('a call the caller cancelled shows as missed for the person called', (t) async {
    await _pump(t, _c('cancelled', out: false));
    expect(find.text('Missed voice call'), findsOneWidget);
  });

  testWidgets('incoming declined: titled "Voice call", accent cross on the accent tint', (t) async {
    await _pump(t, _c('declined', out: false));
    expect(find.text('Voice call'), findsOneWidget);
    expect(find.text('Declined'), findsOneWidget);
    expect(_iconColor(t, Icons.close_rounded), c(t).accent);
    expect(_discColor(t), c(t).accentSoft);
  });

  testWidgets('the whole bubble is one button of at least 44 px that calls again', (t) async {
    var taps = 0;
    await _pump(t, _c('ended', out: true, talk: 272), onTap: () => taps++);
    expect(t.getSize(find.byType(CallLogBubble)).height, greaterThanOrEqualTo(44));
    await t.tap(find.text('Voice call'));
    await t.tap(find.text('11:04 AM'));
    expect(taps, 2);
  });

  testWidgets('screen reader labels', (t) async {
    final handle = t.ensureSemantics();
    Future<void> hears(CallLog call, String label) async {
      await _pump(t, call);
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }

    await hears(_c('ended', out: true, talk: 272), 'Voice call, 4 minutes 32 seconds. Call again');
    await hears(_c('missed', out: true), 'Voice call, no answer. Call again');
    await hears(_c('cancelled', out: true), 'Voice call, cancelled. Call again');
    await hears(_c('declined', out: false), 'Voice call, declined. Call back');
    await hears(_c('missed', out: false), 'Missed voice call. Call back');
    handle.dispose();
  });

  testWidgets('light mode uses the light tokens', (t) async {
    await _pump(t, _c('ended', out: true, talk: 61), mode: Brightness.light);
    final fc = c(t);
    expect(t.widget<Material>(find.byType(Material).last).color, fc.sentBubble);
    expect(_iconColor(t, Icons.call_outlined), fc.ink);
    expect(_discColor(t), isNot(fc.sentBubble), reason: 'the disc is slightly deeper than the bubble');
    await _pump(t, _c('missed', out: false), mode: Brightness.light);
    expect(_discColor(t), c(t).accentSoft);
  });
}
