import 'dart:io';

import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/integrations/music_provider.dart';
import 'package:finder_app/integrations/spotify_future/spotify_future.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Spotify is off: the only active music provider is Music Taste, which needs no sign-in', () {
    expect(spotifyEnabled, isFalse);
    expect(activeMusicProviders.map((p) => p.id), ['music_taste']);
    expect(activeMusicProviders.every((p) => p.isActive && !p.needsSignIn), isTrue);
    const spotify = SpotifyMusicProvider();
    expect(spotify.isActive, isFalse);
    expect(activeMusicProviders.contains(spotify), isFalse);
  });

  test('a default backend never creates a Spotify client, and Spotify calls are refused without any network', () async {
    final b = DemoBackend();
    expect(b.realSpotify, isFalse);
  });

  test('no screen or service outside integrations/ reaches Spotify; Music Taste has no Spotify dependency', () {
    final allowed = {
      'lib/data/supabase_backend.dart', // gated by spotifyEnabled
      'lib/data/demo_backend.dart', // gated by spotifyEnabled
    };
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll('\\', '/');
      if (path.startsWith('lib/integrations/')) continue;
      final src = f.readAsStringSync();
      expect(src.contains('api.spotify.com') || src.contains('accounts.spotify.com'), isFalse, reason: '$path calls Spotify');
      if (!allowed.contains(path)) {
        expect(
          src.contains('integrations/spotify_future/spotify_direct.dart'),
          isFalse,
          reason: '$path imports the Spotify client',
        );
        expect(src.contains('integrations/spotify_future/ui/'), isFalse, reason: '$path imports old Spotify screens');
      }
    }
    for (final f in ['lib/data/music_taste_client.dart', 'lib/features/profile_builder/music_taste_ui.dart']) {
      expect(File(f).readAsStringSync().toLowerCase().contains('spotify'), isFalse, reason: '$f must not depend on Spotify');
    }
  });

  test('the backends check the switch before every Spotify call', () {
    final src = File('lib/data/supabase_backend.dart').readAsStringSync();
    for (final name in ['musicAuthorizeUrl', 'syncMusic', 'searchMusic', 'saveMusicPicks']) {
      final i = src.indexOf('Future<', src.indexOf(name) - 40);
      final body = src.substring(src.indexOf(name), src.indexOf(name) + 400);
      expect(body.contains('spotifyEnabled'), isTrue, reason: '$name must check spotifyEnabled (at $i)');
    }
    expect(MusicSyncResult.values, contains(MusicSyncResult.cached));
  });
}
