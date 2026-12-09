import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/deck/profile_card.dart';
import 'package:finder_app/models/music_taste.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _p = PublicProfile(id: 'p', fullName: 'Arjun K', age: 27, city: 'Kochi', bio: '', primaryPhoto: null, isPremium: false);

Widget _app(MusicTaste taste, {bool still = false, double width = 320, MusicTaste? mine}) => ProviderScope(
  overrides: [
    songArtProvider.overrideWith((ref, k) async => null),
    musicTasteProvider('p').overrideWith((ref) async => taste),
    if (mine != null) ...[
      authUserProvider.overrideWith((ref) => Stream.value('me')),
      musicTasteProvider('me').overrideWith((ref) async => mine),
    ],
  ],
  child: MaterialApp(
    theme: buildTheme(Brightness.dark),
    home: Scaffold(
      body: Center(
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: SizedBox(
            width: width,
            child: const MusicAffinityTag(profile: _p),
          ),
        ),
      ),
    ),
  ),
);

TasteSong _s(int i, {String artist = 'Some Artist'}) => TasteSong(id: '$i', name: 'Song number $i', artist: artist);

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('nothing is shown when they picked no music', (t) async {
    await t.pumpWidget(_app(MusicTaste.empty));
    await _settle(t);
    expect(find.byType(MusicTicker), findsNothing);
  });

  testWidgets('a short list stays still and shows no Spotify', (t) async {
    await t.pumpWidget(
      _app(
        MusicTaste(
          songs: [TasteSong(id: '1', name: 'Go')],
        ),
      ),
    );
    await _settle(t);
    expect(find.byType(MusicTicker), findsOneWidget);
    expect(find.textContaining('Go', findRichText: true), findsOneWidget);
    expect(find.textContaining('Spotify', findRichText: true), findsNothing);
  });

  testWidgets('a long list glides left and loops', (t) async {
    await t.pumpWidget(_app(MusicTaste(songs: [for (var i = 1; i <= 6; i++) _s(i, artist: 'A long artist name here')])));
    await _settle(t);
    expect(find.byType(ShaderMask), findsWidgets, reason: 'gliding strip with soft edges');
    final x0 = t.getTopLeft(find.byType(Row).last).dx;
    await t.pump(const Duration(seconds: 2));
    final x1 = t.getTopLeft(find.byType(Row).last).dx;
    expect(x1, lessThan(x0), reason: 'the names move left');
    await t.pump(const Duration(seconds: 60)); // wraps around without errors
    expect(t.takeException(), isNull);
  });

  testWidgets('reduce motion keeps the names still', (t) async {
    await t.pumpWidget(
      _app(MusicTaste(songs: [for (var i = 1; i <= 6; i++) _s(i, artist: 'A long artist name here')]), still: true),
    );
    await _settle(t);
    final a = t.getTopLeft(find.byType(MusicTicker));
    await t.pump(const Duration(seconds: 3));
    expect(t.getTopLeft(find.byType(MusicTicker)), a);
    expect(find.byType(ShaderMask), findsNothing, reason: 'no gliding strip');
  });

  testWidgets('artists are shown when they picked artists but no songs', (t) async {
    await t.pumpWidget(
      _app(
        const MusicTaste(
          artists: [TasteArtist(id: 'a', name: 'A. R. Rahman')],
        ),
      ),
    );
    await _settle(t);
    expect(find.textContaining('A. R. Rahman', findRichText: true), findsOneWidget);
  });

  testWidgets('songs you both picked show an "N shared" tag', (t) async {
    final theirs = MusicTaste(
      songs: [
        TasteSong(id: '1', name: 'Go', artist: 'X'),
        TasteSong(id: '2', name: 'Up', artist: 'Y'),
      ],
    );
    await t.pumpWidget(
      _app(
        theirs,
        still: true,
        mine: MusicTaste(
          songs: [TasteSong(id: '9', name: 'go', artist: 'x')],
        ),
      ),
    );
    await _settle(t);
    await _settle(t);
    await _settle(t);
    expect(find.text('1 shared'), findsOneWidget);
  });

  testWidgets('no shared tag when nothing is shared', (t) async {
    final theirs = MusicTaste(
      songs: [
        TasteSong(id: '1', name: 'Go', artist: 'X'),
        TasteSong(id: '2', name: 'Up', artist: 'Y'),
      ],
    );
    await t.pumpWidget(
      _app(
        theirs,
        still: true,
        mine: MusicTaste(
          songs: [TasteSong(id: '9', name: 'Other', artist: 'Z')],
        ),
      ),
    );
    await _settle(t);
    await _settle(t);
    await _settle(t);
    expect(find.textContaining('shared'), findsNothing);
  });
}
