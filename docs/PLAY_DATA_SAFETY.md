# Google Play: Data safety, permissions and content answers

Prepared from the app code (`AndroidManifest.xml`, `pubspec.yaml`) and `PRIVACY_POLICY.md`. Answers are the owner's to confirm
before submitting: the Play form is a legal declaration. Re-check this sheet whenever a feature, SDK or provider changes.

## Basics
- App name: Vouby. Package: `com.finderapp.finder`. Category: Dating. Free, with an in-app subscription (Vouby Peek, Rs 79 a month, and Vouby Spotlight, Rs 149 a month).
- Target audience: **18 and over only** (never "families" or "children"). The app checks the date of birth at sign-up.
- Sign-in: mobile number with a one-time code (no passwords, no email sign-in, no third-party sign-in).
- Account deletion URL (Play requires one): `https://fabooluxinterior.github.io/Finder_App/delete-account.html`
  (published by the Pages workflow once the support email is filled in `site/delete-account.html`).
- Privacy policy URL: needs a public address. The `PRIVACY_POLICY.md` text still has `<FILL: ...>` blanks (company name,
  address, grievance officer, emails, backup days); fill them before publishing.
- The app has no ads, no analytics SDK and no crash-reporting SDK.

## Data safety form: what the app collects
"Shared" below means Google's definition: sent to another company for its own use. Companies that only process data for us
(hosting, push delivery, payments, photo safety check) are service providers and are not "sharing".

| Google category / type | Collected | Shared | Why (pick) | Optional? |
|---|---|---|---|---|
| Personal info: Name | Yes | No | App functionality | No (profile name) |
| Personal info: Email address | Yes | No | App functionality, account management (support) | Yes |
| Personal info: User IDs | Yes | No | App functionality | No |
| Personal info: Phone number | Yes | No | App functionality, account management (sign-in) | No |
| Personal info: Other info (date of birth, gender, pronouns, height, work, education, languages, lifestyle answers, prompts, bio) | Yes | No | App functionality, personalisation | Mostly optional; date of birth required |
| Photos and videos: Photos | Yes | No | App functionality (profile, chat, verification selfie) | Profile photos required (4) |
| Audio: Voice or sound recordings | Yes (voice notes, end-to-end encrypted) | No | App functionality | Yes |
| Messages: Other in-app messages | Yes (prompt replies before a chat opens; support tickets) | No | App functionality, support | Yes |
| App activity: App interactions (follow requests, passes, matches, who was suggested) | Yes | No | App functionality, personalisation | No |
| Financial info: Purchase history (subscription status) | Yes (from Google Play through RevenueCat) | No | App functionality | Yes |
| Device or other IDs (push token, device encryption keys) | Yes | No | App functionality | Push token: only if notifications are allowed |
| Location | **No.** The app never reads GPS. The district or city is typed by the person and is profile text | | | |
| Contacts, calendar, files, health, web browsing, app info and performance | No | | | |

Notes for the answers:
- **Chat messages and chat photos are end-to-end encrypted** (we cannot read them). Google does not count data we cannot access
  as collected, so they are not listed. If in doubt, a conservative owner can still declare "Messages".
- **Voice calls** travel through ZEGOCLOUD. We do not record them. Real-time processing is not "collection", but confirm the
  answer from ZEGOCLOUD (email sent to their data protection address) before relying on this. If they say they store audio,
  declare "Voice or sound recordings: shared" and update the privacy policy.
- **Profile photos** are sent to Microsoft Azure AI Content Safety only to get a safety rating (service provider).
- **Music taste** (up to 6 artists and 6 songs the person picks) is searched on the phone directly against Apple's iTunes Search API and Wikipedia/Wikimedia; those two services receive the typed search words and the IP address, we do not. Spotify is no longer offered in the app; data imported by older versions is not used and is deleted with the account.

## Security practices (form questions)
- Data encrypted in transit: **Yes** (HTTPS everywhere).
- Way to request data deletion: **Yes**: in the app (You, Privacy and security, Delete account) and on the deletion web page.
- Independent security review: **No** (do not claim one).
- Follows the Families Policy: **No** (not a children's app).

## Permissions the app declares, and why
| Permission | Used for |
|---|---|
| `INTERNET` | Everything |
| `RECORD_AUDIO` | Voice notes and voice calls |
| `MODIFY_AUDIO_SETTINGS` | Moving sound between the loudspeaker and the ear speaker |
| `WAKE_LOCK` | Keeping a call or voice note running; screen off at the ear |
| `CAMERA` | Verification selfie, photo capture in chat |
| `POST_NOTIFICATIONS` | Popups (optional) |
| `com.android.vending.BILLING` | The Vouby Peek subscription |
| `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE` (up to Android 12) | The recent-photos strip in the chat attach screen |

**Risk to decide before review:** Google restricts `READ_MEDIA_IMAGES` to apps whose core purpose needs broad photo access,
and otherwise asks for the system Photo Picker instead. A dating app that only needs to pick a photo may be asked to remove
it, or to fill a declaration. Options: (a) keep it and justify it ("browse recent photos to attach in chat"), or (b) drop the
recent strip and use the system picker only. Option (b) is the safer approval path; it is a small change if wanted.

## Content rating questionnaire (IARC) and other declarations
- User-generated content: **Yes** (profiles, photos, chat). Mitigations to state: report and block in the app, staff review,
  automatic photo safety check, 18+ age gate, selfie verification.
- Users can interact or share content with each other: **Yes**. Shares the user's location with others: **No**.
- Digital purchases: **Yes** (subscription). Gambling, violence, drugs, profanity from the app itself: **No**.
- Sexual content: the app does not allow nudity; photos are screened. Expect an **18+** (Mature) style rating for a dating app.
- Government, financial, health, news app: **No**. Ads: **No**. Advertising ID: **not used**.

## Store listing text (draft)
- Title (30 characters max): `Vouby: Meet new people`
- Short description (80 max): `Meet verified people nearby. Private chat, voice notes and calls.`
- Full description: write after the owner confirms the feature list; do not claim "completely secure". Chat messages are
  end-to-end encrypted, voice calls are not (they go through ZEGOCLOUD).

## Before the first upload
1. Developer account paid and verified; closed test with at least 12 testers for 14 days (personal accounts).
2. A signed AAB (not the APK) with the upload key stored as GitHub secrets only.
3. Subscription `fast_track_79_monthly` created in Play Console and imported into RevenueCat under entitlement `fast_track`.
4. Privacy policy blanks filled and the page hosted at a public address.
