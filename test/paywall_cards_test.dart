import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/paywall/paywall_sheet.dart';
import 'package:finder_app/models/plans.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('plan cards start closed; a tap opens one, a second tap closes it', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    // The test font is wider than Geist, so the button label overflows here; that is not what is under test.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    final b = DemoBackend();
    await t.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(b), purchasesProvider.overrideWithValue(DemoPurchases(b))],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(onPressed: () => showPaywall(c), child: const Text('open')),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('15 rewinds a month'), findsNothing);
    expect(find.text('50 rewinds a month'), findsNothing);
    await t.tap(find.text('Vouby Peek'));
    await t.pumpAndSettle();
    expect(find.text('15 rewinds a month'), findsOneWidget);
    await t.tap(find.text('Vouby Spotlight'));
    await t.pumpAndSettle();
    expect(find.text('15 rewinds a month'), findsNothing);
    expect(find.text('50 rewinds a month'), findsOneWidget);
    await t.tap(find.text('Vouby Spotlight'));
    await t.pumpAndSettle();
    expect(find.text('50 rewinds a month'), findsNothing);
  });

  testWidgets('demo purchase shows the activation animation, then closes the sheet', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    final b = DemoBackend();
    await t.runAsync(() => b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456'));
    await t.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(b), purchasesProvider.overrideWithValue(ServerDemoPurchases(b))],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(onPressed: () => showPaywall(c), child: const Text('open')),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('(demo)'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('plan-activated')), findsOneWidget);
    expect(find.text('Vouby Peek is active'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('plan-activated')), findsNothing);
    expect(find.text('Vouby Peek is active'), findsOneWidget); // the snack after the sheet closes
    expect(find.text('Your features are unlocked.'), findsNothing);
    await t.pump(const Duration(seconds: 12)); // the delayed plan refreshes
  });

  group('active plan and upgrade', () {
    Future<DemoBackend> open(WidgetTester t, {bool peek = false, bool spotlight = false}) async {
      await t.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final onError = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
      };
      addTearDown(() => FlutterError.onError = onError);
      final b = DemoBackend();
      await t.runAsync(() => b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456'));
      if (spotlight) b.demoUseSpotlightPlan(true);
      if (peek || spotlight) b.setPremium(true);
      await t.pumpWidget(
        ProviderScope(
          overrides: [backendProvider.overrideWithValue(b), purchasesProvider.overrideWithValue(ServerDemoPurchases(b))],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Builder(
              builder: (c) => Scaffold(
                body: TextButton(onPressed: () => showPaywall(c), child: const Text('open')),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      return b;
    }

    testWidgets('no plan: the normal purchase button, no upgrade', (t) async {
      await open(t);
      expect(find.text('Activate Vouby Peek (demo)'), findsOneWidget);
      await t.tap(find.text('Vouby Spotlight'));
      await t.pumpAndSettle();
      expect(find.text('Activate Vouby Spotlight (demo)'), findsOneWidget);
      expect(find.text('Upgrade to Spotlight'), findsNothing);
      expect(find.text('Active'), findsNothing);
      // The perk lists: no "(Free: 25 a day)", no word "plus", a plus icon instead.
      expect(find.textContaining('Free: 25'), findsNothing);
      expect(find.textContaining('plus'), findsNothing);
      expect(find.text('Everything in Peek'), findsOneWidget);
    });

    testWidgets('active Peek: shown as active, no second purchase, upgrade shows the worked-out amount', (t) async {
      final b = await open(t, peek: true);
      expect(find.text('Active'), findsOneWidget);
      expect(find.byKey(const Key('plan-active-note')), findsOneWidget);
      expect(find.textContaining('Activate'), findsNothing, reason: 'no purchase of the plan already held');
      await t.tap(find.text('Vouby Spotlight'));
      await t.pumpAndSettle();
      await t.tap(find.text('Upgrade to Spotlight'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('plan-upgrade')), findsOneWidget);
      expect(find.text('₹149 / month'), findsOneWidget);
      expect(find.text('− ₹79'), findsOneWidget);
      expect(find.text('₹70'), findsOneWidget);
      expect(find.textContaining('₹149 a month'), findsOneWidget, reason: 'the renewal is the full Spotlight price');
      await t.tap(find.text('Upgrade to Spotlight').last);
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('plan-activated')), findsOneWidget);
      expect(find.text('Vouby Spotlight is active'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 12));
      expect((await t.runAsync(b.planLimits))!.tier, PlanTier.spotlight);
      expect((await t.runAsync(b.upgradeQuote))!.reason, 'ALREADY_SPOTLIGHT');
    });

    testWidgets('active Spotlight: shown as active, no purchase or upgrade of either plan', (t) async {
      await open(t, spotlight: true);
      expect(find.text('Active'), findsOneWidget);
      expect(find.byKey(const Key('plan-active-note')), findsOneWidget);
      expect(find.textContaining('Activate'), findsNothing);
      expect(find.text('Upgrade to Spotlight'), findsNothing);
      await t.tap(find.text('Vouby Peek'));
      await t.pumpAndSettle();
      expect(find.textContaining('which includes everything in Peek'), findsOneWidget);
      expect(find.textContaining('Activate'), findsNothing);
    });
  });
}
