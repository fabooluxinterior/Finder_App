import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/onboarding/dob.dart';
import 'package:finder_app/features/onboarding/dob_sheet.dart';
import 'package:finder_app/features/profile_builder/height_ruler.dart';
import 'package:finder_app/features/suggestions/age_range_picker.dart';

Widget _host(Widget child) => MaterialApp(
  theme: buildTheme(Brightness.light),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  test('feet and inches, quick picks and days in month', () {
    expect(feetInches(168), '5′6″');
    expect(feetInches(183), '6′0″');
    expect(heightQuickPicks(168), contains(168));
    expect(heightQuickPicks(168).length, 5);
    expect(daysInMonth(2024, 2), 29);
    expect(daysInMonth(2025, 2), 28);
  });

  testWidgets('age picker steppers and quick pick', (t) async {
    var v = const RangeValues(25, 35);
    await t.pumpWidget(
      StatefulBuilder(
        builder: (c, set) => _host(AgeRangePicker(values: v, onChanged: (n) => set(() => v = n))),
      ),
    );
    await t.tap(find.bySemanticsLabel('Raise From'));
    await t.pump();
    expect(v.start, 26);
    await t.tap(find.bySemanticsLabel('Lower To'));
    await t.pump();
    expect(v.end, 34);
    await t.tap(find.text('30–35'));
    await t.pump();
    expect(v, const RangeValues(30, 35));
  });

  testWidgets('height ruler buttons and chips', (t) async {
    var cm = 168;
    await t.pumpWidget(_host(HeightRuler(value: cm, onChanged: (v) => cm = v)));
    await t.tap(find.bySemanticsLabel('One centimetre taller'));
    await t.pump();
    expect(cm, 169);
    await t.tap(find.text('150'));
    await t.pump();
    expect(cm, 150);
    await t.tap(find.text('ft'));
    await t.pump();
    expect(find.text('4′11″'), findsWidgets);
  });

  testWidgets('dob sheet never returns under 18', (t) async {
    final today = DateTime(2026, 12, 14);
    DateTime? out;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => out = await showDobSheet(c, initial: DateTime(2020, 1, 1), today: today),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.textContaining('You’re 18'), findsOneWidget);
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(out, latestAdultDob(today));
    expect(ageOn(out!, today), greaterThanOrEqualTo(18));
  });
}
