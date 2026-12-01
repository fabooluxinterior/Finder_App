# Pending list (kept for the owner and for any session that continues this work)

Last updated: 2026-12-01. No secrets or codes belong in this file.

## Needs the owner
1. StartMessaging approval (1-2 business days), then: add the `STARTMESSAGING_API_KEY` secret through the secure form, switch the
   Send SMS hook on, test one real SMS.
2. After real SMS works: delete the test phone/OTP entries in Supabase (Authentication, Sign In / Providers, Phone). They are a
   login shortcut on the live app.
3. ZEGOCLOUD: confirm in the console that no recording or mixing feature is on; email their privacy officer (dpo@zegocloud.com):
   is call audio recorded or stored, how long is call data kept, is there end-to-end encryption and how is it enabled;
   regenerate the AppSign and callback secret (they were visible in an earlier screenshot).
4. Decide on the privacy policy line about voice calls (carried by ZEGOCLOUD, not recorded by Vouby, not end-to-end encrypted) and
   about deleted accounts (the other person keeps the chat on their phone). Draft first, owner approves.
5. Decide on end-to-end encrypted calls: ask ZEGOCLOUD first, or build peer-to-peer WebRTC (needs a relay server, days of work).
6. Install the latest published APK over the current app (never uninstall or sign out) on both test phones.

## Needs testing on real phones (nothing below is confirmed on a phone)
7. Camera: chat attach camera and selfie capture.
8. Calls: audio engine fix, echo and volume, centred call screen.
9. Call history cards: live update, missed call unread, tap to call back.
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
