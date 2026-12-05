import 'dart:convert';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/music_taste_client.dart';
import 'package:finder_app/features/profile_builder/music_taste_ui.dart';
import 'package:finder_app/models/music_taste.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});

/// A fake of iTunes + Wikipedia + Commons. [free] controls whether the lead image is free-licensed.
MockClient fakeWeb({bool free = true, bool commonsHasOne = false, List<String>? log}) => MockClient((req) async {
  log?.add(req.url.host);
  final q = req.url.queryParameters;
  if (req.url.host == 'itunes.apple.com') {
    if (q['entity'] == 'musicArtist') {
      return _json({
        'results': [
          {'artistId': 11, 'artistName': 'A. R. Rahman', 'primaryGenreName': 'Film'},
          {'artistId': 11, 'artistName': 'Duplicate', 'primaryGenreName': 'Film'},
          {'artistId': 12, 'artistName': 'Shreya Ghoshal', 'primaryGenreName': 'Bollywood'},
        ],
      });
    }
    return _json({
      'results': [
        {
          'trackId': 501,
          'trackName': 'Kesariya',
          'artistName': 'Arijit Singh',
          'artworkUrl100': 'https://is1-ssl.mzstatic.com/image/x/100x100bb.jpg',
          'trackViewUrl': 'https://music.apple.com/in/song/501',
        },
        {
          'trackId': 502,
          'trackName': 'Unsafe',
          'artistName': 'Someone',
          'artworkUrl100': 'http://evil.example/100x100bb.jpg',
          'trackViewUrl': 'https://evil.example/s',
        },
      ],
    });
  }
  if (req.url.host == 'en.wikipedia.org') {
    if (q['titles']?.startsWith('File:') ?? false) {
      return _json({
        'query': {
          'pages': {
            '9': {
              'imageinfo': [
                {
                  'thumburl': 'https://upload.wikimedia.org/thumb/AR.jpg',
                  'descriptionurl': 'https://commons.wikimedia.org/wiki/File:AR.jpg',
                  'extmetadata': {
                    'Artist': {'value': '<a href="x">Jane Doe</a>'},
                    'LicenseShortName': {'value': free ? 'CC BY-SA 4.0' : 'Fair use'},
                    'NonFree': {'value': free ? 'false' : 'true'},
                  },
                },
              ],
            },
          },
        },
      });
    }
    final name = q['titles'] ?? '';
    if (name == 'A. R. Rahman') {
      return _json({
        'query': {
          'pages': {
            '1': {'title': 'A. R. Rahman', 'pageimage': 'AR.jpg'},
          },
        },
      });
    }
    return _json({
      'query': {'pages': <String, Object>{}},
    });
  }
  if (req.url.host == 'commons.wikimedia.org') {
    if (!commonsHasOne) {
      return _json({
        'query': {'pages': <String, Object>{}},
      });
    }
    return _json({
      'query': {
        'pages': {
          '5': {
            'title': 'File:Shreya Ghoshal 2019.jpg',
            'index': 1,
            'imageinfo': [
              {
                'thumburl': 'https://upload.wikimedia.org/thumb/SG.jpg',
                'descriptionurl': 'https://commons.wikimedia.org/wiki/File:SG.jpg',
                'extmetadata': {
                  'Artist': {'value': 'John'},
                  'LicenseShortName': {'value': 'CC BY 3.0'},
                },
              },
            ],
          },
        },
      },
    });
  }
  return http.Response('nope', 404);
});

void main() {
  songLinkTests();
  group('MusicTasteClient', () {
    test('searches artists (deduplicated) and songs (unsafe links dropped, cover upgraded to 300px)', () async {
      final c = MusicTasteClient(client: fakeWeb());
      final artists = await c.searchArtists('rahman');
      expect(artists.map((a) => a.name), ['A. R. Rahman', 'Shreya Ghoshal']);
      final songs = await c.searchSongs('kesariya');
      expect(songs.first.art, 'https://is1-ssl.mzstatic.com/image/x/300x300bb.jpg');
      expect(songs.first.url, 'https://music.apple.com/in/song/501');
      expect(songs.last.art, isNull, reason: 'http host is refused');
      expect(songs.last.url, isNull, reason: 'a non-Apple link is refused');
    });

    test('adds a free portrait with its credit, licence and source', () async {
      final c = MusicTasteClient(client: fakeWeb());
      final a = await c.withPortrait(const TasteArtist(id: '11', name: 'A. R. Rahman'));
      expect(a.photo, 'https://upload.wikimedia.org/thumb/AR.jpg');
      expect(a.credit, 'Jane Doe');
      expect(a.license, 'CC BY-SA 4.0');
      expect(a.source, 'https://commons.wikimedia.org/wiki/File:AR.jpg');
    });

    test('a non-free (fair use) image is never used', () async {
      final c = MusicTasteClient(client: fakeWeb(free: false));
      final a = await c.withPortrait(const TasteArtist(id: '11', name: 'A. R. Rahman'));
      expect(a.photo, isNull);
    });

    test('falls back to Wikimedia Commons, and to initials when nothing is free', () async {
      final c = MusicTasteClient(client: fakeWeb(commonsHasOne: true));
      final a = await c.withPortrait(const TasteArtist(id: '12', name: 'Shreya Ghoshal'));
      expect(a.photo, 'https://upload.wikimedia.org/thumb/SG.jpg');
      expect(a.credit, 'John');
      final none = await MusicTasteClient(client: fakeWeb()).withPortrait(const TasteArtist(id: '99', name: 'Nobody Known'));
      expect(none.photo, isNull);
    });

    test('a network failure is not remembered as "no photo"', () async {
      var down = true;
      final c = MusicTasteClient(
        timeout: const Duration(seconds: 1),
        client: MockClient((r) async {
          if (down) throw http.ClientException('offline');
          return fakeWeb().get(r.url).then((x) => x);
        }),
      );
      const artist = TasteArtist(id: '11', name: 'A. R. Rahman');
      expect((await c.withPortrait(artist)).photo, isNull);
      down = false;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect((await c.withPortrait(artist)).photo, isNotNull);
    });

    test('safeUrl only allows https on the expected hosts', () {
      expect(MusicTasteClient.safeUrl('https://music.apple.com/x', ['apple.com']), isNotNull);
      expect(MusicTasteClient.safeUrl('http://music.apple.com/x', ['apple.com']), isNull);
      expect(MusicTasteClient.safeUrl('https://apple.com.evil.example/x', ['apple.com']), isNull);
      expect(MusicTasteClient.safeUrl('javascript:alert(1)', ['apple.com']), isNull);
    });
  });

  test('demo backend: save, read back, capped at 6, counts toward completion', () async {
    final b = DemoBackend();
    await b.verifyOtp(OtpChannel.phone, '+919876543210', '123456');
    await b.setDob(DateTime(1998, 3, 3));
    await b.createProfile(fullName: 'Asha Menon', city: 'Kochi', details: const ProfilePatch({}));
    final me = (await b.myProfile())!;
    expect((await b.musicTasteOf(me.id)).isEmpty, isTrue);
    await b.saveMusicTaste(
      MusicTaste(
        artists: [for (var i = 0; i < 9; i++) TasteArtist(id: '$i', name: 'Artist $i')],
        songs: const [TasteSong(id: '1', name: 'Kesariya', artist: 'Arijit Singh')],
      ),
    );
    final t = await b.musicTasteOf(me.id);
    expect(t.artists, hasLength(6));
    expect(t.songs.single.name, 'Kesariya');
    expect((await b.myProfile())!.musicLinked, isTrue);
  });

  test('MusicTaste.fromJson tolerates junk', () {
    expect(MusicTaste.fromJson(null).isEmpty, isTrue);
    expect(
      MusicTaste.fromJson({
        'artists': 'x',
        'songs': [1, 2],
      }).isEmpty,
      isTrue,
    );
    final t = MusicTaste.fromJson({
      'artists': [
        {'id': 1, 'name': 'A', 'photo': null},
      ],
      'songs': [
        {'id': '5', 'name': 'S', 'artist': 'X', 'art': null, 'url': null},
      ],
    });
    expect(t.artists.single.id, '1');
    expect(t.songs.single.artist, 'X');
  });

  testWidgets('profile card shows the songs and the credits sheet (no artists)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    const taste = MusicTaste(
      songs: [
        TasteSong(id: '9', name: 'Kesariya', artist: 'Arijit Singh', url: 'https://music.apple.com/in/song/9'),
        TasteSong(id: '10', name: 'Naatu Naatu', artist: 'Rahul Sipligunj'),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: const Scaffold(
          body: SingleChildScrollView(child: MusicTasteCard(taste: taste)),
        ),
      ),
    );
    expect(find.text('Music taste'), findsOneWidget);
    expect(find.text('FAV SONGS'), findsOneWidget);
    expect(find.text('FAVOURITE ARTISTS'), findsNothing);
    expect(find.text('Kesariya'), findsOneWidget);
    expect(find.text('Zero audio stored'), findsOneWidget);
    await tester.tap(find.byTooltip('Credits and sources'));
    await tester.pump(const Duration(milliseconds: 600)); // the vinyl icon turns forever, so never pumpAndSettle here
    expect(find.text('Credits & sources'), findsOneWidget);
    expect(find.text('Apple Music ↗'), findsOneWidget, reason: 'only the song with a link has one');
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker: search songs, add up to 6, save, and it is stored on the profile', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final backend = DemoBackend();
    late final String myId;
    await tester.runAsync(() async {
      await backend.verifyOtp(OtpChannel.phone, '+919876543210', '123456');
      await backend.setDob(DateTime(1998, 3, 3));
      await backend.createProfile(fullName: 'Asha Menon', city: 'Kochi', details: const ProfilePatch({}));
      myId = (await backend.myProfile())!.id;
    });
    final client = MusicTasteClient(client: fakeWeb());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend), musicTasteClientProvider.overrideWithValue(client)],
        child: MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Scaffold(body: MusicTastePickerSheet(myId: myId)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Favourite songs'), findsOneWidget);
    expect(find.text('0/6'), findsOneWidget);
    expect(find.text('Artists 0/6'), findsNothing, reason: 'artists were removed');
    await tester.enterText(find.byType(TextField), 'kesariya');
    await tester.pump(const Duration(milliseconds: 450)); // debounce
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Kesariya').first);
    await tester.pump();
    expect(find.text('1/6'), findsOneWidget);
    expect(find.text('Added'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump();
    final saved = await backend.musicTasteOf(myId);
    expect(saved.artists, isEmpty);
    expect(saved.songs.single.name, 'Kesariya');
    expect(saved.songs.single.url, 'https://music.apple.com/in/song/501');
    expect(tester.takeException(), isNull);
  });
}

void songLinkTests() {
  test('a song opens the song itself, not its album page', () {
    const s = TasteSong(id: '1440833098', name: 'x', url: 'https://music.apple.com/in/album/abc/1440833090?i=1440833098');
    expect(s.songUrl, 'https://music.apple.com/in/song/1440833098');
    const odd = TasteSong(id: 'abc', name: 'x', url: 'https://music.apple.com/in/album/abc/1?i=2');
    expect(odd.songUrl, odd.url, reason: 'no numeric id: keep the stored link');
  });
}
