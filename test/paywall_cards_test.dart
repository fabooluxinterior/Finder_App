import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/paywall/paywall_sheet.dart';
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
    expect(find.text('30 rewinds a month'), findsNothing);
    await t.tap(find.text('Vouby Peek'));
    await t.pumpAndSettle();
    expect(find.text('15 rewinds a month'), findsOneWidget);
    await t.tap(find.text('Vouby Spotlight'));
    await t.pumpAndSettle();
    expect(find.text('15 rewinds a month'), findsNothing);
    expect(find.text('30 rewinds a month'), findsOneWidget);
    await t.tap(find.text('Vouby Spotlight'));
    await t.pumpAndSettle();
    expect(find.text('30 rewinds a month'), findsNothing);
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
}
