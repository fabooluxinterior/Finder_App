# Spotify: switched off, ready for later

**Status: off.** Vouby does not use Spotify. There is no Spotify sign-in, no Spotify API call, and no Spotify key or
secret is needed in production, in the app build or in CI. The music option people use is **Music Taste**: up to 6
favourite artists and 6 songs, searched on the phone (Apple iTunes Search, artist photos from Wikimedia), no login.

## Where the Spotify code lives (all inactive)

| What | Where |
|---|---|
| One code switch | `lib/integrations/spotify_future/spotify_future.dart` (`spotifyEnabled = false`) |
| Provider seam | `lib/integrations/music_provider.dart` (`NormalMusicProvider` active, `SpotifyMusicProvider` inactive) |
| On-phone sign-in (PKCE) and API client | `lib/integrations/spotify_future/spotify_direct.dart` |
| Old connect panel, picker, profile card | `lib/integrations/spotify_future/ui/` (not reachable from any screen) |
| Server functions | `supabase/functions/music-connect`, `music-callback`, `music-sync`, `music-pick`, `_shared/spotify*.ts` (not called by the app; not needed) |
| Stored data (kept, never deleted) | tables `music_accounts`, `music_oauth_states`; columns `profiles.music_linked`, `music_artist_ids`; functions `store_my_music`, `service_music_store_v2` |

The backends check `spotifyEnabled` before any Spotify call, so while it is `false` nothing reaches Spotify.

## Before you switch it on

Spotify only gives apps wide access after an approval (an "extended quota" request). Until then an app works for a few
allow-listed users only. Check Spotify's current requirements on developer.spotify.com first. Vouby's plan was to wait
until it has enough active users to qualify (about 400,000).

## How to switch it on later

1. Create an app at developer.spotify.com and request extended access. Note the client ID and secret.
2. Add `flutter_web_auth_2` back to `pubspec.yaml` and, in `spotify_direct.dart`, restore the `_webAuth` call
   (`FlutterWebAuth2.authenticate(url: url.toString(), callbackUrlScheme: scheme)`).
3. Add back to `AndroidManifest.xml`: the `vouby-spotify://callback` activity from `flutter_web_auth_2`
   (`com.linusu.flutter_web_auth_2.CallbackActivity`) and, for the server flow, a `vouby://music` VIEW intent filter.
4. Set the server secrets (never in the app): `SPOTIFY_CLIENT_ID`, `SPOTIFY_CLIENT_SECRET`, `SPOTIFY_REDIRECT_URI`
   (the deployed `music-callback` URL), optional `MUSIC_RETURN_URL=vouby://music`. Add the redirect URI in the Spotify app.
5. Deploy the four functions (`supabase functions deploy music-connect music-callback music-sync music-pick`).
6. Put an entry for Spotify back in `supabase/functions/_shared/config_status.ts` so the admin app shows it.
7. Register `SpotifyMusicProvider` (make it active), show the connect panel in the profile editor where wanted, and
   set `spotifyEnabled = true`.
8. Update the Privacy Policy (section 9) and the Play Data Safety form, then run the full test suites.

Do not delete the Spotify tables or rows. Existing users' music data stays as it is.
