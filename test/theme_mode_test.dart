import 'dart:math' as math;

import 'package:finder_app/app.dart';
import 'package:finder_app/core/config.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/chat/chat_screen.dart' show readTickColor;
import 'package:finder_app/features/profile/appearance_sheet.dart';
import 'package:finder_app/features/profile/my_profile_screen.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double _contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Paints [over] on top of [under] so translucent colours are judged as they are seen.
Color _flat(Color over, Color under) => Color.alphaBlend(over, under);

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
  return b;
}

Widget _app(DemoBackend b, ThemeMode initial, Widget home) => ProviderScope(
  overrides: [
    backendProvider.overrideWithValue(b),
    purchasesProvider.overrideWithValue(DemoPurchases(b)),
    initialThemeModeProvider.overrideWithValue(initial),
  ],
  child: Consumer(
    builder: (context, ref, _) => MaterialApp(
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ref.watch(themeModeProvider),
      home: home,
    ),
  ),
);

Brightness _shown(WidgetTester t) => Theme.of(t.element(find.byType(Navigator).first)).brightness;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('preference', () {
    test('names round-trip and an unset or unknown value keeps the original dark look', () {
      for (final m in ThemeMode.values) {
        expect(parseThemeMode(themeModeName(m)), m);
      }
      expect(parseThemeMode(null), ThemeMode.dark);
      expect(parseThemeMode('nonsense'), ThemeMode.dark);
    });

    test('a choice is stored on the phone and restored by the next start', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(themeModeProvider), ThemeMode.dark, reason: 'nothing chosen yet: the original look');
      await c.read(themeModeProvider.notifier).set(ThemeMode.system);
      expect(c.read(themeModeProvider), ThemeMode.system);
      expect((await SharedPreferences.getInstance()).getString('theme_mode'), 'system');
      expect(await loadThemeMode(), ThemeMode.system, reason: 'the next launch reads it before the first frame');
      await c.read(themeModeProvider.notifier).set(ThemeMode.light);
      expect(await loadThemeMode(), ThemeMode.light);
    });

    test('signing out does not reset the look', () async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      final b = await _signedIn();
      await b.signOut();
      expect(await loadThemeMode(), ThemeMode.light);
      await b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456');
      expect(await loadThemeMode(), ThemeMode.light, reason: 'and signing back in keeps it');
    });
  });

  group('applying it', () {
    testWidgets('the whole app is light, dark or follows the phone, and reacts to the phone changing while open', (t) async {
      final b = (await t.runAsync(_signedIn))!;
      addTearDown(() => t.platformDispatcher.clearAllTestValues());
      // The sample people's photo files are not part of the test bundle; ignore only that image-loading noise.
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.library != 'image resource service') oldHandler?.call(d);
      };
      addTearDown(() => FlutterError.onError = oldHandler);

      Future<void> start(ThemeMode m) async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              backendProvider.overrideWithValue(b),
              purchasesProvider.overrideWithValue(DemoPurchases(b)),
              initialThemeModeProvider.overrideWithValue(m),
            ],
            child: const FinderApp(),
          ),
        );
        await t.pump(const Duration(milliseconds: 600));
      }

      t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await start(ThemeMode.dark);
      expect(_shown(t), Brightness.dark, reason: 'Dark ignores a light phone');
      await start(ThemeMode.light);
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await t.pump();
      await t.pump(const Duration(milliseconds: 400)); // the theme change animates for ~200 ms
      expect(_shown(t), Brightness.light, reason: 'Light ignores a dark phone');

      await start(ThemeMode.system);
      t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await t.pump();
      await t.pump(const Duration(milliseconds: 400)); // the theme change animates for ~200 ms
      expect(_shown(t), Brightness.light, reason: 'System default on a light phone');
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await t.pump();
      await t.pump(const Duration(milliseconds: 400)); // the theme change animates for ~200 ms
      expect(_shown(t), Brightness.dark, reason: 'the phone switched to dark while the app was open: no restart needed');
      t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await t.pump();
      await t.pump(const Duration(milliseconds: 400)); // the theme change animates for ~200 ms
      expect(_shown(t), Brightness.light, reason: 'and back to light');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 60)); // let the app's own timers run out
    });

    testWidgets('the Appearance sheet shows the current choice, applies a tap at once and remembers it', (t) async {
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = (await t.runAsync(_signedIn))!;
      await t.pumpWidget(
        _app(
          b,
          ThemeMode.dark,
          Builder(
            builder: (c) => Scaffold(
              body: TextButton(onPressed: () => showAppearanceSheet(c), child: const Text('open')),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      for (final l in ['Light', 'Dark', 'System default']) {
        expect(find.text(l), findsOneWidget);
      }
      expect(find.text('Match your phone’s light or dark setting automatically.'), findsOneWidget);
      Finder selected(String key) => find.descendant(of: find.byKey(ValueKey('theme-$key')), matching: find.byType(CustomPaint));
      // the tick is drawn only on the selected card
      final dark = selected('dark').evaluate().length;
      final light = selected('light').evaluate().length;
      expect(dark, greaterThan(light), reason: 'Dark is marked as the current choice');

      await t.tap(find.byKey(const ValueKey('theme-light')));
      await t.pumpAndSettle();
      expect(_shown(t), Brightness.light, reason: 'applies immediately');
      expect(selected('light').evaluate().length, greaterThan(selected('dark').evaluate().length));
      expect((await SharedPreferences.getInstance()).getString('theme_mode'), 'light');

      await t.tap(find.byKey(const ValueKey('theme-system')));
      await t.pumpAndSettle();
      expect((await SharedPreferences.getInstance()).getString('theme_mode'), 'system');
    });

    testWidgets('the You screen has an Appearance row that shows the choice and opens the sheet', (t) async {
      await t.binding.setSurfaceSize(const Size(390, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = (await t.runAsync(_signedIn))!;
      await t.pumpWidget(_app(b, ThemeMode.system, const MyProfileScreen()));
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('System default'), findsOneWidget, reason: 'the row names the current choice');
      await t.tap(find.text('Appearance'));
      await t.pump(const Duration(milliseconds: 600)); // the verified tick shines forever, so never pumpAndSettle here
      expect(find.text('Choose how Vouby looks on this phone.'), findsOneWidget);
    });
  });

  group('readability (WCAG contrast) of the palettes', () {
    for (final (name, c) in [('light', FinderColors.light), ('dark', FinderColors.dark)]) {
      test('$name: text, secondary text, buttons and badges are readable', () {
        // normal text needs 4.5, large or bold interface text 3.
        void atLeast(String what, Color fg, Color bg, double min) {
          expect(_contrast(_flat(fg, bg), bg), greaterThanOrEqualTo(min), reason: '$name: $what');
        }

        atLeast('main text on the page', c.ink, c.paper, 7);
        atLeast('main text on cards', c.ink, c.surface, 7);
        atLeast('body text on cards', c.ink2, c.surface, 4.5);
        atLeast('secondary text on the page', c.ink3, c.paper, 4.5);
        atLeast('secondary text on cards', c.ink3, c.surface, 4.5);
        atLeast('captions and placeholders on the page', c.muted, c.paper, 4.5);
        atLeast('captions and placeholders on cards', c.muted, c.surface, 4.5);
        atLeast('Fast-Track title on its card', c.goldTitle, c.goldSoft, 4.5);
        atLeast('Fast-Track body on its card', c.goldBody, c.goldSoft, 4.5);
        atLeast('my chat bubble text', c.onSent, c.sentBubble, 7);
        atLeast('read ticks on my bubble', readTick(c), c.sentBubble, 3);
        atLeast('orange accent used as bold text or icons', c.accent, c.surface, 3);
        atLeast('small orange text on tinted chips', c.accentText, c.accentSoft, 4.5);
        atLeast('small orange text on cards', c.accentText, c.surface, 4.5);
        atLeast('success green', c.ok, c.surface, 3);
      });
    }
  });
}

/// The read-tick colour the chat uses for this palette (kept here so the contrast check follows the real function).
Color readTick(FinderColors c) => readTickColor(c);
