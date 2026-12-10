import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vouby_admin/api.dart';
import 'package:vouby_admin/demo_api.dart';
import 'package:vouby_admin/main.dart';
import 'package:vouby_admin/models_premium.dart';
import 'package:vouby_admin/pages/premium.dart';
import 'package:vouby_admin/ui.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

Future<DemoAdminApi> _admin() async {
  final api = DemoAdminApi();
  await api.verifyPhoneCode('9188774739', '123456');
  await api.verifyAuthenticator('654321');
  return api;
}

void _size(WidgetTester t, double w, [double h = 900]) {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  test('calendar months: 3 months, 6 months, 1 year, and month-end days are clamped', () {
    final d = DateTime(2026, 8, 31, 10);
    expect(addMonths(d, 6), DateTime(2027, 2, 28, 10));
    expect(addMonths(DateTime(2026, 11, 30), 3), DateTime(2027, 2, 28));
    expect(addMonths(DateTime(2027, 11, 30), 3), DateTime(2028, 2, 29), reason: 'leap year');
    expect(PremiumDuration.oneYear.endsFrom(DateTime(2026, 12, 1)), DateTime(2027, 12, 1));
    expect(PremiumDuration.lifetime.endsFrom(DateTime(2026, 12, 1)), isNull, reason: 'lifetime never ends');
    expect(PremiumDuration.parse('3m'), PremiumDuration.threeMonths);
  });

  test('grant: every length, duplicates are skipped, many people at once', () async {
    final api = await _admin();
    final people = await api.premiumCandidates('sh');
    final free = people.where((p) => !p.hasActive).map((p) => p.userId).toList();
    expect(free.length, greaterThanOrEqualTo(2));
    final before = await api.premiumOverview();
    final r = await api.grantPremium(free.take(2).toList(), PremiumDuration.oneYear);
    expect(r.granted, 2);
    final again = await api.grantPremium([free.first], PremiumDuration.threeMonths);
    expect(again.granted, 0);
    expect(again.skipped.single.reason, 'already_active');
    final after = await api.premiumOverview();
    expect(after.active, before.active + 2);
    final list = await api.premiumMembers(filter: '1y');
    expect(list.rows.every((m) => m.duration == PremiumDuration.oneYear && m.expiresAt != null), isTrue);
    await expectLater(api.grantPremium(const [], PremiumDuration.sixMonths), throwsA(isA<AdminException>()));
  });

  test('revoke needs a reason, switches the member off, and keeps the history', () async {
    final api = await _admin();
    final member = (await api.premiumMembers(filter: 'active')).rows.first;
    await expectLater(api.revokePremium(member.userId, ' '), throwsA(isA<AdminException>()));
    await api.revokePremium(member.userId, 'Testing');
    final now = (await api.premiumMembers()).rows.firstWhere((m) => m.userId == member.userId);
    expect(now.status, PremiumStatus.revoked);
    final history = await api.premiumHistory(userId: member.userId);
    expect(history.first.event, 'revoked');
    expect(history.first.reason, 'Testing');
    expect(history.any((e) => e.event == 'granted'), isTrue, reason: 'earlier history is kept');
    await expectLater(
      api.revokePremium(member.userId, 'again'),
      throwsA(isA<AdminException>()),
      reason: 'nothing left to revoke',
    );
    // a revoked person can be granted again
    expect((await api.grantPremium([member.userId], PremiumDuration.threeMonths)).granted, 1);
  });

  test('search, filters, sorting and paging', () async {
    final api = await _admin();
    expect((await api.premiumMembers(query: 'zzzz')).rows, isEmpty);
    final life = await api.premiumMembers(filter: 'lifetime');
    expect(life.rows.every((m) => m.status == PremiumStatus.lifetime), isTrue);
    final page = await api.premiumMembers(limit: 1);
    expect(page.rows.length, 1);
    expect(page.total, greaterThan(1));
    final named = await api.premiumMembers(sort: 'name');
    final names = named.rows.map((m) => m.name).toList();
    expect(names, [...names]..sort());
  });

  for (final w in [320.0, 360.0, 390.0, 430.0, 768.0, 1024.0, 1280.0, 1440.0, 1920.0]) {
    testWidgets('Premium page renders without overflow at ${w.toInt()} px wide', (t) async {
      _size(t, w);
      final api = await _admin();
      await t.pumpWidget(
        MaterialApp(
          theme: adminTheme(),
          home: Scaffold(body: PremiumPage(api: api)),
        ),
      );
      await _settle(t);
      expect(find.text('Grant Premium'), findsOneWidget);
      expect(find.text('Total members'), findsOneWidget);
      expect(find.text('Members'), findsOneWidget);
      expect(find.text('Revoke'), findsWidgets);
      expect(t.takeException(), isNull, reason: 'no overflow or layout errors');
    });
  }

  testWidgets('Grant Premium: search, pick two people, choose 1 year, review, confirm', (t) async {
    _size(t, 1280);
    final api = await _admin();
    await t.pumpWidget(
      MaterialApp(
        theme: adminTheme(),
        home: Scaffold(body: PremiumPage(api: api)),
      ),
    );
    await _settle(t);
    final before = (await api.premiumOverview()).active;
    await t.tap(find.text('Grant Premium'));
    await _settle(t);
    expect(find.text('Who should get Premium?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Next'), findsOneWidget);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Next')).onPressed, isNull, reason: 'pick someone first');
    await t.enterText(find.byType(TextField).last, 'sh');
    await _settle(t);
    await t.pump(const Duration(milliseconds: 400));
    await _settle(t);
    final boxes = find.byType(CheckboxListTile);
    expect(boxes, findsWidgets);
    var picked = 0;
    for (var i = 0; i < boxes.evaluate().length && picked < 2; i++) {
      final tile = t.widget<CheckboxListTile>(boxes.at(i));
      if (tile.onChanged != null) {
        await t.tap(boxes.at(i));
        await t.pump();
        picked++;
      }
    }
    expect(picked, 2);
    await t.tap(find.widgetWithText(FilledButton, 'Next'));
    await _settle(t);
    expect(find.text('How long?'), findsOneWidget);
    final dlg = find.byType(Dialog);
    for (final l in ['3 months', '6 months', '1 year', 'Lifetime']) {
      expect(find.descendant(of: dlg, matching: find.text(l)), findsOneWidget);
    }
    await t.tap(find.descendant(of: dlg, matching: find.text('1 year')));
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Review'));
    await _settle(t);
    expect(find.text('Review and confirm'), findsOneWidget);
    expect(find.textContaining('paid plans'), findsOneWidget);
    await t.tap(find.descendant(of: dlg, matching: find.widgetWithText(FilledButton, 'Grant Premium')));
    await _settle(t);
    expect((await api.premiumOverview()).active, before + 2);
    expect(find.text('Review and confirm'), findsNothing, reason: 'the dialog closed');
  });

  testWidgets('Revoke Premium: reason first, then a final confirmation', (t) async {
    _size(t, 1280);
    final api = await _admin();
    await t.pumpWidget(
      MaterialApp(
        theme: adminTheme(),
        home: Scaffold(body: PremiumPage(api: api)),
      ),
    );
    await _settle(t);
    final active = (await api.premiumOverview()).active;
    await t.tap(find.widgetWithText(OutlinedButton, 'Revoke').first);
    await _settle(t);
    final cont = find.widgetWithText(FilledButton, 'Continue');
    expect(t.widget<FilledButton>(cont).onPressed, isNull, reason: 'a reason is required');
    await t.enterText(find.byType(TextField).last, 'No longer needed');
    await t.pump();
    await t.tap(cont);
    await _settle(t);
    expect(find.text('Final confirmation'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Revoke Premium'));
    await _settle(t);
    expect((await api.premiumOverview()).active, active - 1);
    await t.tap(find.text('Activity history'));
    await _settle(t);
    expect(find.text('Revoked'), findsWidgets);
    expect(find.textContaining('No longer needed'), findsOneWidget);
  });

  testWidgets('Shell: full sidebar on desktop, icon rail on tablet, drawer on phone; Premium is admin only', (t) async {
    final api = await _admin();
    for (final (w, kind) in [(1440.0, 'desktop'), (820.0, 'tablet'), (390.0, 'phone')]) {
      _size(t, w, 900);
      await t.pumpWidget(AdminApp(api: api));
      await _settle(t);
      expect(find.text('Vouby admin'), kind == 'desktop' ? findsOneWidget : findsNothing, reason: kind);
      expect(find.byTooltip('Menu'), kind == 'desktop' ? findsNothing : findsOneWidget, reason: kind);
      if (kind == 'tablet') expect(find.byTooltip('Premium'), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'no overflow at $kind');
      if (kind == 'phone') {
        await t.tap(find.byTooltip('Menu'));
        await _settle(t);
        expect(find.text('Premium'), findsOneWidget);
        expect(find.text('Find a page'), findsOneWidget);
      }
    }
  });

  for (final w in [1440.0, 820.0, 390.0]) {
    testWidgets('Every menu page opens without errors at ${w.toInt()} px', (t) async {
      final api = await _admin();
      _size(t, w, 1300);
      await t.pumpWidget(AdminApp(api: api));
      await _settle(t);
      const pages = [
        'Users',
        'Suspended accounts',
        'Verification',
        'Premium',
        'Reports',
        'Photo review',
        'Security events',
        'Audit log',
        'Support tickets',
        'Auto-replies',
        'Notifications',
        'Vouby messages',
        'Fun lines & calling',
        'Staff',
        'Integrations & credentials',
        'Database & Data Migration',
      ];
      for (final p in pages) {
        if (w < 1000) {
          await t.tap(find.byTooltip('Menu'));
          await _settle(t);
        }
        if (w < 600 || w >= 1000) {
          final menuSearch = w < 600
              ? find.descendant(of: find.byType(Drawer), matching: find.byType(TextField))
              : find.byType(TextField).first;
          await t.enterText(menuSearch, p.split(' ').first);
          await _settle(t);
        }
        if (w >= 600 && w < 1000) {
          // the tablet rail shows icons only: open by tooltip
          await t.tap(find.byTooltip(p).first);
        } else {
          expect(find.widgetWithText(ListTile, p), findsWidgets, reason: 'menu item $p');
          await t.tap(find.widgetWithText(ListTile, p).first);
        }
        await _settle(t);
        expect(t.takeException(), isNull, reason: '$p at ${w.toInt()}');
      }
    });
  }
}
