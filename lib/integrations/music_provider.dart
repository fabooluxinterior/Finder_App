/// The music sources Vouby can offer. Only [NormalMusicProvider] (Music Taste: favourite artists and songs picked by
/// search, no login) is active. [SpotifyMusicProvider] is a placeholder that is never registered and makes no calls.
///
/// This is deliberately small: it names the seam where a Spotify connection would plug in later without touching the
/// Music Taste screens. See `docs/SPOTIFY_FUTURE.md`.
abstract class MusicProvider {
  const MusicProvider();

  /// Stable id, e.g. 'music_taste'.
  String get id;

  /// Whether the app may use this provider right now.
  bool get isActive;

  /// Whether using it needs the person to sign in to a third party.
  bool get needsSignIn;
}

/// Music Taste: up to 6 artists and 6 songs, searched on the phone, no account needed.
class NormalMusicProvider extends MusicProvider {
  const NormalMusicProvider();

  @override
  String get id => 'music_taste';

  @override
  bool get isActive => true;

  @override
  bool get needsSignIn => false;
}

/// Future Spotify connection. Inactive: never registered, never called. Credentials are not needed or kept for it.
class SpotifyMusicProvider extends MusicProvider {
  const SpotifyMusicProvider();

  @override
  String get id => 'spotify';

  @override
  bool get isActive => false;

  @override
  bool get needsSignIn => true;
}

/// The providers the app offers today, in order. Spotify is not in the list.
const activeMusicProviders = <MusicProvider>[NormalMusicProvider()];
