import 'package:finder_app/core/config.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/profile/my_profile_screen.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the Instagram link is built from the configured handle only', () {
    if (AppConfig.instagramHandle.isEmpty) {
      expect(AppConfig.instagramUri, isNull);
    } else {
      expect(AppConfig.instagramUri.toString(), 'https://www.instagram.com/${AppConfig.instagramHandle}/');
    }
  });

  testWidgets('You shows the Instagram row under Get verified only when a handle is configured', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final b = DemoBackend();
    await t.runAsync(() async {
      await b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456');
      await b.setDob(DateTime(1998, 3, 3));
      await b.acknowledgeStandards('2026-11-11');
      await b.recordConsent(AppConfig.policyVersion);
      await b.createProfile(fullName: 'Asha Menon', city: 'Kochi', details: const ProfilePatch({ProfilePatch.gender: 'woman'}));
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(b), purchasesProvider.overrideWithValue(DemoPurchases(b))],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const MyProfileScreen()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 100));
    }
    final row = find.byKey(const ValueKey('instagram-row'));
    if (AppConfig.instagramUri == null) {
      expect(row, findsNothing);
    } else {
      expect(row, findsOneWidget);
      expect(find.text('Follow'), findsOneWidget);
      expect(t.getTopLeft(row).dy, greaterThan(t.getTopLeft(find.text('Get verified')).dy), reason: 'sits below Get verified');
    }
  });
}
