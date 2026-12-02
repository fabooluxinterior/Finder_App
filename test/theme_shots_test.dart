// Visual audit helper: renders the real app in light and dark and writes PNGs when THEME_SHOTS=<dir> is set.
// It asserts nothing about pixels; it only fails if a screen throws while building.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:finder_app/app.dart';
import 'package:finder_app/core/config.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/chat/chat_screen.dart';
import 'package:finder_app/features/help/help_center_screen.dart';
import 'package:finder_app/features/help/my_tickets_screen.dart';
import 'package:finder_app/features/help/notifications_screen.dart';
import 'package:finder_app/features/paywall/paywall_sheet.dart';
import 'package:finder_app/features/profile/appearance_sheet.dart';
import 'package:finder_app/features/profile/blocked_users_screen.dart';
import 'package:finder_app/features/profile/follow_lists_screen.dart';
import 'package:finder_app/features/profile/profile_detail_screen.dart';
import 'package:finder_app/features/profile/profile_editor_screen.dart';
import 'package:finder_app/features/security/security_center_screen.dart';
import 'package:finder_app/features/suggestions/discovery_preferences_screen.dart';
import 'package:finder_app/features/verification/verification_screen.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _fonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(rootBundle.load(f));
    }
    await l.load();
  }

  await load('Geist', [
    'assets/fonts/Geist-Regular.ttf',
    'assets/fonts/Geist-Medium.ttf',
    'assets/fonts/Geist-SemiBold.ttf',
    'assets/fonts/Geist-Bold.ttf',
  ]);
  await load('PhosphorRegular', ['assets/fonts/Phosphor-Regular.ttf']);
  await load('PhosphorBold', ['assets/fonts/Phosphor-Bold.ttf']);
  await load('PhosphorFill', ['assets/fonts/Phosphor-Fill.ttf']);
}

Future<DemoBackend> _signedIn() async {
  final b = DemoBackend();
  await b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456');
  await b.setDob(DateTime(1998, 3, 3));
  await b.acknowledgeStandards('2026-11-11');
  await b.recordConsent(AppConfig.policyVersion);
  await b.setContactEmail('asha@example.com');
  await b.createProfile(
    fullName: 'Asha Menon',
    city: 'Kochi',
    details: const ProfilePatch({
      ProfilePatch.gender: 'woman',
      ProfilePatch.bio: 'Filter coffee and long walks by the sea.',
      ProfilePatch.prefGenders: ['man'],
      ProfilePatch.interestTags: ['Hiking', 'Chess', 'Poetry', 'Baking', 'Cycling'],
      ProfilePatch.prompts: [
        {'prompt_id': 'p1', 'answer': 'Evening chai at Fort Kochi'},
        {'prompt_id': 'p4', 'answer': 'Sunrise, appam, nap'},
      ],
    }),
  );
  for (var i = 0; i < 4; i++) {
    await b.uploadPhoto(Uint8List.fromList(List.filled(1000 + i, 7)), mime: 'image/webp');
  }
  await b.completeOnboarding();
  final reqs = (await b.incomingRequests()).requests;
  if (reqs.isNotEmpty) await b.respondToRequest(reqs.first.id, accept: true);
  return b;
}

void main() {
  final dir = Platform.environment['THEME_SHOTS'];
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('screens in ${mode.name}', skip: dir == null, (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.runAsync(_fonts);
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = (await t.runAsync(_signedIn))!;
      final key = GlobalKey();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            backendProvider.overrideWithValue(b),
            purchasesProvider.overrideWithValue(DemoPurchases(b)),
            initialThemeModeProvider.overrideWithValue(mode),
          ],
          child: RepaintBoundary(key: key, child: const FinderApp()),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pump(const Duration(milliseconds: 120));
        }
      }

      Future<void> shot(String name) async {
        await settle();
        final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 1.5)))!;
        final data = (await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png)))!;
        File('$dir/${mode.name}_$name.png').writeAsBytesSync(data.buffer.asUint8List());
      }

      for (var i = 0; i < 40; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pump(const Duration(milliseconds: 150));
      }
      Future<void> tab(String label) async {
        final i = ['Discover', 'Suggestions', 'Requests', 'Chats', 'You'].indexOf(label);
        await t.tapAt(Offset(390 * (i + 0.5) / 5, 844 - 34));
        await shot('tab_${label.toLowerCase()}');
      }

      await shot('1_discover');
      await tab('Suggestions');
      await tab('Requests');
      await tab('Chats');
      await tab('You');
      t.takeException();
    });
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('pushed screens in ${mode.name}', skip: dir == null, (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.runAsync(_fonts);
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = (await t.runAsync(_signedIn))!;
      final conns = (await t.runAsync(() => b.connections()))!;
      final peer = conns.firstWhere((c) => c.hasChat).profile;
      final me = (await t.runAsync(() => b.myProfile()))!;
      final key = GlobalKey();
      Future<void> show(String name, Widget screen, {bool paywall = false}) async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              backendProvider.overrideWithValue(b),
              purchasesProvider.overrideWithValue(DemoPurchases(b)),
              initialThemeModeProvider.overrideWithValue(mode),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                theme: buildTheme(Brightness.light),
                darkTheme: buildTheme(Brightness.dark),
                themeMode: mode,
                home: screen,
              ),
            ),
          ),
        );
        for (var i = 0; i < 14; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pump(const Duration(milliseconds: 120));
        }
        final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 1.5)))!;
        final data = (await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png)))!;
        File('$dir/${mode.name}_$name.png').writeAsBytesSync(data.buffer.asUint8List());
      }

      await show('chat', ChatScreen(peer: peer));
      await show('detail', ProfileDetailScreen(profile: peer));
      await show('editor', const ProfileEditorScreen());
      await show('verification', const VerificationScreen());
      await show('help', const HelpCenterScreen());
      await show('notifications', const NotificationsScreen());
      await show('security', const SecurityCenterScreen());
      await show('discovery', const DiscoveryPreferencesScreen());
      await show('tickets', const MyTicketsScreen());
      await show('blocked', const BlockedUsersScreen());
      await show('follows', const FollowListsScreen());
      await show(
        'paywall',
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(onPressed: () => showPaywall(c), child: const Text('open')),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 150));
      }
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 1.5)))!;
      final data = (await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png)))!;
      File('$dir/${mode.name}_paywall.png').writeAsBytesSync(data.buffer.asUint8List());
      await show(
        'appearance_base',
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(onPressed: () => showAppearanceSheet(c), child: const Text('open')),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 150));
      }
      final b2 = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final i2 = (await t.runAsync(() => b2.toImage(pixelRatio: 1.5)))!;
      final d2 = (await t.runAsync(() => i2.toByteData(format: ui.ImageByteFormat.png)))!;
      File('$dir/${mode.name}_appearance.png').writeAsBytesSync(d2.buffer.asUint8List());
      expect(me.id.isNotEmpty, isTrue);
    });
  }
}
