import 'package:finder_app/features/deck/profile_card.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/models/profile_completion.dart';
import 'package:flutter_test/flutter_test.dart';

PublicProfile _p({List<String> photos = const [], String? primary}) => PublicProfile(
  id: 'x',
  fullName: 'A B',
  age: 26,
  city: 'Kochi',
  bio: '',
  primaryPhoto: primary,
  isPremium: false,
  photos: photos,
);

void main() {
  group('completion: the same numbers as the database tests (supabase/tests/120)', () {
    test('a full profile is exactly 100, too-large inputs never pass 100, an empty profile is 0', () {
      expect(
        ProfileCompletion.compute(
          photos: 4,
          occupation: 'x',
          education: 'y',
          lifestyleCount: 6,
          languages: 2,
          tags: 9,
          bio: 'b' * 30,
          prompts: 5,
          music: true,
        ),
        100,
      );
      expect(
        ProfileCompletion.compute(
          photos: 99,
          occupation: 'x',
          education: 'y',
          lifestyleCount: 8,
          languages: 2,
          tags: 99,
          bio: 'b' * 30,
          prompts: 99,
          music: true,
        ),
        100,
        reason: 'even a lifestyle count above the catalog cannot push the total past 100',
      );
      expect(ProfileCompletion.compute(photos: 0), 0);
      expect(ProfileCompletion.compute(photos: -3), 0, reason: 'a negative count never goes below 0');
    });

    test('half points round up like the database (3 photos = 22.5 -> 23)', () {
      expect(ProfileCompletion.compute(photos: 3), 23);
      expect(ProfileCompletion.compute(photos: 1), 8, reason: '7.5 -> 8');
    });

    test('the breakdown never shows more than the share of a part', () {
      final parts = ProfileCompletion.of(_p()).parts;
      for (final e in parts.entries) {
        expect(e.value.$1, lessThanOrEqualTo(e.value.$2), reason: e.key);
      }
    });
  });

  group('empty image cards are never drawn', () {
    test('blank photo entries are dropped', () {
      expect(_p(photos: ['', 'https://x/a', '  ', 'https://x/b']).allPhotos, ['https://x/a', 'https://x/b']);
    });

    test('card pages: one page per real photo, prompts in between, no blank photo page', () {
      final pages = cardPages(_p(photos: ['', 'https://x/a']));
      expect(pages.whereType<PhotoPage>().length, 1);
      expect(pages.whereType<PhotoPage>().single.url, 'https://x/a');
    });

    test('an old row with only a primary photo still shows it; a blank primary shows the single initials page', () {
      expect(_p(primary: 'https://x/p').allPhotos, ['https://x/p']);
      expect(_p(primary: '').allPhotos, isEmpty);
      expect(cardPages(_p(primary: '')).single, isA<PhotoPage>());
    });
  });
}
