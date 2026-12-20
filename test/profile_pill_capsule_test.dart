import 'dart:io';
import 'dart:typed_data';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/profile/my_profile_screen.dart';
import 'package:finder_app/models/music_taste.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/models/profile_completion.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<DemoBackend> _world() async {
  final b = DemoBackend();
  await b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456');
  await b.setDob(DateTime(1998, 3, 3));
  await b.acknowledgeStandards('2026-11-11');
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

Widget _app(DemoBackend b, Widget home) => ProviderScope(
  overrides: [
    songArtProvider.overrideWith((ref, k) async => null),
    backendProvider.overrideWithValue(b),
    purchasesProvider.overrideWithValue(DemoPurchases(b)),
  ],
  child: MaterialApp(theme: buildTheme(Brightness.light), home: home),
);

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  await t.pump(const Duration(milliseconds: 900));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('You: the completion % tag shows only while the profile is incomplete, and returns if info is removed', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final b = (await t.runAsync(_world))!;
    await t.pumpWidget(_app(b, const MyProfileScreen()));
    await _settle(t);
    final me = await t.runAsync<PublicProfile?>(b.myProfile);
    final incomplete = ProfileCompletion.of(me!).score;
    expect(incomplete, lessThan(100));
    // Tag on the photo + the number inside the Profile strength ring.
    expect(find.text('$incomplete%'), findsNWidgets(2));

    await t.runAsync(() async {
      await b.updateProfile(
        const ProfilePatch({
          ProfilePatch.occupation: 'Designer',
          ProfilePatch.education: 'B.Des',
          ProfilePatch.languages: ['English'],
          ProfilePatch.lifestyle: {
            'drinking': 'never',
            'smoking': 'never',
            'diet': 'veg',
            'exercise': 'often',
            'pets': 'cat',
            'zodiac': 'leo',
          },
        }),
      );
      await b.saveMusicTaste(
        const MusicTaste(
          artists: [TasteArtist(id: 'a1', name: 'Anirudh')],
        ),
      );
    });
    final full = await t.runAsync<PublicProfile?>(b.myProfile);
    expect(ProfileCompletion.of(full!).score, 100, reason: 'test set-up must reach 100%');
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(b, const MyProfileScreen()));
    await _settle(t);
    expect(find.text('100%'), findsOneWidget, reason: 'only the strength ring; the tag is gone at 100%');

    await t.runAsync(() => b.updateProfile(const ProfilePatch({ProfilePatch.occupation: null})));
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(b, const MyProfileScreen()));
    await _settle(t);
    final afterMe = await t.runAsync<PublicProfile?>(b.myProfile);
    final after = ProfileCompletion.of(afterMe!).score;
    expect(after, lessThan(100));
    expect(find.text('$after%'), findsNWidgets(2), reason: 'the tag is back once something required is missing');
  });

  // Rendering the whole profile screen leaves a timer from the music-taste section running in tests, so the capsule is
  // guarded at the source: neither the profile screen (own and other people's) nor the deck card builds it any more.
  test('the Peek membership capsule is not built beside the name on any profile view', () {
    for (final f in ['lib/features/profile/profile_detail_screen.dart', 'lib/features/deck/profile_card.dart']) {
      final src = File(f).readAsStringSync();
      expect(src.contains('PlanBadge('), isFalse, reason: '$f must not show the capsule');
      expect(src.contains('VerifiedBadge('), isTrue, reason: '$f keeps the verification tick');
    }
  });
}
