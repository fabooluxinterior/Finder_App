/// Spotify is OFF in Vouby. Nothing here runs: no sign-in, no Spotify API calls, no server secrets are needed.
///
/// Everything Spotify-specific lives in this folder (`spotify_direct.dart`, `ui/`) and in the four server functions
/// `music-connect`, `music-callback`, `music-sync`, `music-pick`. The normal music option is Music Taste
/// (`lib/features/profile_builder/music_taste_ui.dart`), which has no Spotify dependency.
///
/// To switch Spotify on one day, follow `docs/SPOTIFY_FUTURE.md`. Until then this stays `false`; the backends check
/// it before any Spotify call, so flipping it is the single code switch (the rest is configuration).
const bool spotifyEnabled = false;
