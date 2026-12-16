# Pending list (kept for the owner and for any session that continues this work)

Last updated: 2026-12-01. No secrets or codes belong in this file.

## Needs the owner
1. DONE (2026-12-01): StartMessaging real SMS works. The key, the Send SMS hook and an active template
   (`STARTMESSAGING_TEMPLATE_ID`, "Your {{appName}} OTP is {{otp}}...") are set; a real text was Delivered at Rs 0.25. Remaining:
   top up the StartMessaging balance, and set a texts-per-hour limit in Supabase (Authentication, Rate Limits).
2. Delete the remaining test phone/OTP entries in Supabase (Authentication, Sign In / Providers, Phone) once real login is
   confirmed. They are a login shortcut on the live app. Keep one test number only until Google Play reviewers have tested.
3. ZEGOCLOUD: confirm in the console that no recording or mixing feature is on; email their privacy officer (dpo@zegocloud.com):
   is call audio recorded or stored, how long is call data kept, is there end-to-end encryption and how is it enabled;
   regenerate the AppSign and callback secret (they were visible in an earlier screenshot).
4. Decide on the privacy policy line about voice calls (carried by ZEGOCLOUD, not recorded by Vouby, not end-to-end encrypted) and
   about deleted accounts (the other person keeps the chat on their phone). Draft first, owner approves.
5. Decide on end-to-end encrypted calls: ask ZEGOCLOUD first, or build peer-to-peer WebRTC (needs a relay server, days of work).
6. Install the latest published APK over the current app (never uninstall or sign out) on both test phones.

15. **Before the Play Store release: turn screenshots back OFF.** For now they are allowed so the app can be shown and tested.
    Set `vouby.allowScreenshots=false` in `android/gradle.properties` (one line), then build. The app's own wording ("No
    screenshots", "Screenshots are off") reappears by itself. The CI log prints a warning on every build while it is `true`.

## Needs testing on real phones
Confirmed by the owner on 2026-12-01: camera (attach and selfie), call audio and echo, call history cards.
7. Screen off near the ear: during a connected call (speaker off) and while a voice note plays.
8. (done) 9. (done)
10. Deleted account flow (use a spare test account): reason question, kept chat, note, disabled text bar.
11. Two-phone call test, including with the app closed.

## Not built or deferred
12. Ringing when the app is closed (Firebase push + ZEGOCLOUD console setup). Today calls ring only while the app is open.
13. Google Play: AAB build, Data safety form, store listing, web page for account deletion, closed test if required.
14. Deferred photo items: "small update" banner for users with fewer than 4 photos; server-side live photo count; selfies as
    WebP; disk cache for chat images.
15. Malware scanner (ClamAV) is not hosted: uploads use only the built-in checks.
16. OpenAI key for the AI nudity check on automatic photo approval (not configured).
17. Live head-turn selfie check (believed never built).
18. Smaller app: download the face model only when needed.
19. Dashboard page for the anonymous deletion reasons (stored in `account_deletion_reasons`; query with SQL for now).

## Facts worth remembering
- Never delete or reset production data; migrations are additive (see CLAUDE.md). Live Supabase project is applied through the
  Supabase tools with the owner's confirmation.
- Live migrations so far include `chat_calls` (20261223) and `deleted_peers_and_reasons` (20261224); edge function
  `delete-account` is deployed at version 14.
- Calls: ZEGOCLOUD Express, audio only, token from the `call-token` function; the call screen says nothing about encryption by
  the owner's choice, so the privacy policy must carry that information.

## Audit of 2026-12-01 (read-only: code, live database, functions, advisors)
Findings, most important first. Nothing here was changed yet.
A. DONE 2026-12-01 (owner approved in writing): the 15 seed test accounts were deleted from production (users 25 to 10, profiles
   23 to 8, media rows 112 to 52, swipes 76 to 16; 7 real onboarded users unchanged; 0 chats, calls or reports were involved).
   A text copy of the 15 profiles is kept in `public.removed_seed_accounts_backup` (drop it when no longer wanted). OPEN: their 60
   encrypted photo files are still in the storage bucket `media_encrypted` (Supabase blocks deleting files through SQL): delete the 15
   folders named by these user ids in Storage: b83c06e6-c12d-4d82-b565-96e749bbb86a, 50deb66b-5969-447d-8683-b36e143b2eb1,
   13b45a76-88f2-491a-b4f3-f1a95136663c, 161baadb-4546-4e99-ae92-06b73df1e200, 804b5ede-86bb-4049-9905-2a7446f6ee54,
   9eda3187-d24a-4df7-846c-b76cbd5fdd2b, 741c64cf-2e66-44e2-9c84-e164bce9a2ad, 1c8286a0-eb8c-44c0-93e4-d9bc00ab43ce,
   8c39107e-2b3e-48d6-a3e0-f3c59a070bcb, 2df37865-da07-4b20-a37b-a4513b53c89b, 68801863-cb1d-44ab-9efc-d1f7cbac4e73,
   131403a0-c057-47c8-bca1-019f4caa2235, 8859b51f-68a3-47c1-9ee7-555ac98a8a80, c5e2d84b-593c-428f-b353-da9c324be55e,
   b294d313-4968-4457-9254-7dc177c44b7b. They are encrypted and their keys are gone, so nobody can read them.
   (Was: 15 seed test accounts (`@seed.vouby.invalid`, all onboarded) sit next to 7 real onboarded users, so real people
   see fake profiles in the feed. Decide whether to remove them before launch (deleting accounts needs the owner's approval).
B. The `seed-test-profiles` edge function is still deployed (JWT check off). It is inert now (its one-time secret row is gone, so it
   answers 401) but it is dead code on production: delete it in the Supabase dashboard.
C. The Supabase project shows the FREE plan: no automatic daily backups, projects can pause after inactivity. Upgrade (or confirm
   backups) before launch; CLAUDE.md asks for a backup check before risky changes.
D. Supabase security advisor: 1 ERROR (view `public.my_media` is SECURITY DEFINER: review it filters by the caller); 2 WARN: trigger
   functions `tg_media_tombstone` and `tg_profiles_verified_notice` callable by anon through the API (revoke EXECUTE, additive);
   16 functions with a mutable search_path (set one); leaked-password protection off (matters only if passwords are used; may need
   a paid plan). The 177 "signed-in users can call" warnings and 28 "RLS on, no policies" notes are by design.
E. Queues: 4 photos waiting for review, 1 open support ticket.
F. DONE 2026-12-01: Photo AI check is live. Azure AI Content Safety (free tier F0, East US, resource vouby-safety-fab) is the first provider,
   then OpenAI, Google, then manual review; process-image v23 and admin-config-status v22 were deployed with the manual GitHub workflow
   `Deploy Supabase functions` (needs the repo secret SUPABASE_ACCESS_TOKEN; delete that secret and the 7-day Supabase token when not
   needed). First test photo: provider azure, all scores 0, approved. Azure budget alert set (Rs 200). Remember: create only Free (F0) resources.
G. No TODO/FIXME in the app code; all 49 repo migrations are live; every repo function is deployed.

- REMINDER (owner said "skip, remind me after"): set Supabase SMS rate limit (suggest 30/hour) at Auth > Rate limits, and top up StartMessaging, before launch. Also still open: remove test sign-in numbers (3810, 8545, 3176, 6412) in Auth > Providers > Phone.

- REMINDER (owner): later move ALL providers to a different account (Supabase database, ZEGOCLOUD calling, StartMessaging SMS API, Azure, GitHub secrets). Before that: new project/keys via secure form, re-run migrations (supabase db push), redeploy functions, update app build config (anon key, URL), re-point SMS hook, regenerate ZEGO keys. Existing user data must be exported/migrated, never reset (see CLAUDE.md).

- REMINDER (owner): email dpo@zegocloud.com (do you store call audio / where / how long; is E2EE with our own keys available). Decision on E2EE calls: keep as is for launch, revisit after ZEGO answers.
