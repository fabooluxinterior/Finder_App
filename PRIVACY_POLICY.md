# Vouby Privacy Policy

**Last updated: December 2026.** Draft: have this reviewed by a lawyer before publishing (India's Digital Personal Data Protection Act, 2023, and Google Play's User Data policy).

Vouby ("we", "us") is run from **Ponnani, Malappuram, Kerala, India**. This policy explains, in plain words, what we collect, why, who can see it, who helps us run the app, how long we keep it, and what control you have.

- **Grievance Officer:** Anil Krishna PV, voubysupport@gmail.com
- **Privacy requests:** voubysupport@gmail.com

## The short version

- We collect what a dating app needs: your number to sign in, a profile you build, photos, and the connections and chats you make.
- **We never collect your GPS location.** Your place is only the district or city you type.
- **Your chats are end-to-end encrypted. We cannot read them.** Voice calls are different: the sound travels through a calling provider and is not end-to-end encrypted. We do not record calls.
- We do not sell your data, show ads, or use advertising or analytics trackers.
- You can edit your profile, leave, or delete your account in the app at any time.

## 1. What we collect

### 1.1 What you give us

| Information | Why | Who can see it |
|---|---|---|
| Mobile number | Signing you in with one-time codes (no passwords) | Only you and our systems. Never shown to other users |
| Contact email (optional, added after sign-up, not verified) | Account and support messages, replies to your tickets | Only you and our systems. Not shown to others and not used to sign in |
| Date of birth | Confirming you are 18 or older and showing your age | Only you. Others see your age, never your date of birth |
| Name, district or city, bio, interests, photos | Your profile | Every signed-in Vouby user, except people you blocked or who blocked you |
| Optional details: gender, pronouns, height, work, education, languages, lifestyle answers (looking for, exercise, drinking, smoking, star sign, background) | Making your profile and suggestions better | Every signed-in Vouby user, as above |
| Prompt answers (up to 3) | Conversation starters on your profile | Every signed-in Vouby user, as above |
| Music taste: up to 6 favourite artists and 6 songs you pick (see §6) | Showing your taste on your profile and finding shared taste | Every signed-in Vouby user, as above |
| Discovery preferences (age range, who you want to see) | Choosing who appears in Discover and Suggestions, both ways | Only you and our systems |
| Verification selfie and the pose you were asked to make | Confirming your photos are really you | Only our trained verification staff. Never other users |
| Support tickets: category, subject, description, optional screenshot, ticket history | Answering your request | You and our support staff |
| Reports you make: the messages or photos you choose to include, and your description | Keeping Vouby safe | Our safety team only |
| Your choice of reason when you delete your account (optional) | Learning why people leave | Stored without your name or account id |

### 1.2 What is created when you use Vouby

| Information | Why | Who can see it |
|---|---|---|
| Follow requests, passes, matches, blocks, and the reply you send to a prompt with a request | Running the core features | You and the other person (a prompt reply is **not** end-to-end encrypted because it is sent before a chat opens) |
| Who we suggested to you, when, and why | Not repeating suggestions and keeping to the daily limit | Only you and our systems |
| Message details: who messaged whom, when, delivery and read status | Delivering messages, unread counts and receipts | Our systems; read status is shown to the other person |
| Messages, voice notes and photos you send | Chat | **Only you and the other person** (end-to-end encrypted, see §4) |
| Scheduled messages (encrypted before they leave your phone) | Sending your message at the time you chose | Held by our servers as unreadable encrypted data until delivery. Only the other person can open it |
| Voice calls: that a call took place, between whom, when it started and ended, and whether it was missed | Ringing the other person, showing call history in your chat | You and the other person. **Call audio is not recorded by us** (see §4) |
| Online and last-active time | Showing "online" or "last seen" in a chat | People you are connected to (and have not blocked, either way) |
| In-app notices (trial reminders, support updates, safety and verification notices) | Telling you about your account | Only you |
| Policy acceptances (which version, when) | Keeping a record of your consent | You and our systems |
| Subscription status (and any complimentary Fast-Track period granted by our team) | The Fast-Track subscription | You. Payment details stay with Google Play; we never see them |
| Free trial: start and end dates, and a one-way fingerprint (salted hash) of your phone number or email | Giving each person one 7-day free trial. The fingerprint cannot be turned back into your number or email | Our systems only |
| Reports made about you, moderation decisions and account restrictions | Reviewing reports fairly | Our safety team. You are told a restriction and its reason, never who reported you |
| Security logs: sign-in events, devices and sessions, rate-limit hits, failed access attempts | Protecting accounts and finding abuse | Our security staff |

### 1.3 What comes from your phone

| Information | Why | Who can see it |
|---|---|---|
| Push token (only if you allow notifications) and device type | Delivering popup notifications | Our systems and Google Firebase Cloud Messaging. You can turn this off in *You → Popup notifications* |
| Public encryption keys for each of your devices | Making end-to-end encryption work | People you are connected to (public keys only; private keys never leave your phone) |
| Camera, microphone and photo access (only after the phone asks you) | Verification selfie and chat photos; voice notes and calls; choosing photos | Not collected by us unless you take or pick something and send it |
| Your IP address and basic request details | Needed to connect to any server; used for security and rate limits | Our hosting provider and security staff |

**What we never show other users:** your phone number, email, date of birth, exact location, or links to other social media. Phone numbers, social handles and links are blocked in names, bios and interests and filtered from the first messages of a chat. We remove location data (GPS) and other hidden metadata from every photo before storing it.

**What Vouby does not do:** no GPS or background location, no contact-list upload, no ads, no advertising ID, no analytics or crash-tracking SDKs, no sale or rental of your data, no reading of your messages.

## 2. Photos and verification

- Photos go into a private quarantine area first. We check they are real images, remove hidden metadata, and screen them automatically for nudity and violence. An image-safety service receives the photo only to return a safety rating (see §8); nothing else is sent with it. Some photos are reviewed by a person before they appear.
- Each stored photo is encrypted with its own key (AES-256-GCM). Those keys are encrypted with a master key kept outside our database.
- Photos are never at a public link. Every view checks that the viewer is signed in and allowed to see it.
- Before upload your phone resizes each photo to at most 1080 pixels and converts it to a compact WebP file (under 100 KB). When you replace or remove a photo, we delete the stored file straight away. Photos you view may be kept as a private cache on your phone and are cleared when they are removed or replaced.
- **Verification selfies** use the same pipeline but are never shown on your profile. Your phone checks your head position with an on-device face tool (Google ML Kit), which works on your phone and does not send the picture to Google. Only verification staff can view the selfie, every view is logged, and it is deleted 30 days after the review. The blue Verified tick shows on your profile once approved.

## 3. Suggestions

We suggest people using shared interests, shared music taste (only artists both of you chose), matching lifestyle answers, the same district, and how complete their profile is. Each suggestion says why. We never use your messages, the content of your photos or your exact location for this. There is no automated decision that blocks you from the app.

## 4. How your conversations are protected

- Messages, voice notes and photos are **end-to-end encrypted** on your phone before they are sent, using the Olm / Double Ratchet protocol (the one used by Matrix, via the `vodozemac` library). Only your devices and the other person's devices have the keys.
- **We cannot read your messages or listen to your voice notes**, and we have no way to decrypt them. That includes our staff, our hosting providers, and anyone who obtains our servers' data.
- **Photos you receive are checked on your own phone.** A small model that runs offline blurs photos that look explicit. The photo is not sent anywhere for this check and we never see it. The model (about 24 MB) is downloaded once from our public release page. You can always tap View or Report.
- **Voice calls are not end-to-end encrypted.** The sound travels through our calling provider, ZEGOCLOUD. We do not record or keep calls. The provider carries the audio and sees that a call took place; it never receives your phone number, only a random account id. Calls are only possible between two connected people, after the waiting period, and never with someone you blocked.
- We can see that a message was sent, between whom, and when. We need this to deliver it.
- **Delete for me** removes a message from your phone only. **Delete for everyone** (your own messages, within 7 days) asks the other person's phone to remove it. We cannot force an altered or old app to comply.
- **Disappearing messages**, if you switch them on, are removed from both phones after the time you chose.
- Encrypted copies are deleted from our servers once your device receives them, or after 30 days if a device never collects them.
- Your conversation history is stored on your phone, encrypted with a key in your phone's secure hardware. Signing out does not delete it. It is deleted when you delete your account, clear the app's data or uninstall the app (it cannot be recovered afterwards).

## 5. Moderation and what moderators can see

Because chats are end-to-end encrypted, moderators cannot see them unless **you choose to share them**.
- When you report someone you choose exactly which messages or photos to include. You see a preview and confirm; they are decrypted on your phone and nothing else from the chat is shared. We never take screenshots of your screen or other apps.
- Every report is reviewed by a person. Accounts are never restricted automatically because of the number of reports. Outcomes are no action, a warning, limits, suspension, a ban or content removal; false reports are recorded.
- Only trained members of our safety team can open report evidence. They must use two-step verification and record a reason, and every access is permanently logged.
- If someone reports that a profile **appears to belong to someone under 18**, we hide it from Discover until a moderator reviews it.
- Report evidence is deleted 90 days after the report is closed.

## 6. Music taste (and Spotify)

- You can add up to 6 favourite artists and 6 songs. When you type in the search box, your phone sends the words you typed (and the country code IN) **directly to Apple's public iTunes Search service**. Artist pictures are looked up on **Wikipedia and Wikimedia Commons**, and only pictures with a free licence are used. Apple and Wikimedia receive your search words and your IP address, as any website would; we do not receive their copy of this and no account of yours is shared.
- What we store with your profile: the artist and song names, their catalogue ids, links to artwork and to the Apple page, and for artist pictures the author, licence and source link. We do not download or re-host any music or pictures.
- Spotify is **no longer offered** in the app. The app no longer asks you to connect Spotify, and new Spotify data is not collected. If you connected Spotify in an earlier version, that old data is not used for anything in the current app. You can ask us to delete it at voubysupport@gmail.com, and it is deleted when you delete your account. You can also remove Vouby's access in your Spotify account under Apps.

## 7. How we use your information, and why

- **To run the service you asked for:** signing you in, showing your profile, delivering messages and calls, suggestions, subscriptions (this is the agreement between you and us, and your consent when you create the account).
- **To keep people safe:** checking photos, verification, reports, blocking under-18 accounts and abuse, security logs (our legitimate safety interest and legal duties).
- **To support you:** answering tickets and sending account notices.
- **To meet the law:** keeping records the law requires and answering lawful requests.
- **Not for:** advertising, selling, profiling for third parties or training outside AI systems on your content.

When we rely on your consent (for example, your profile details or notifications), you can withdraw it at any time by editing or removing the detail, switching the permission off, or deleting your account. Withdrawing consent for something the app needs (for example, your date of birth) means we can no longer provide the account.

## 8. Who helps us run Vouby

We share only with companies that process data for us under contract, and with authorities where the law requires it. We never sell data.

| Who | What they receive | Why |
|---|---|---|
| Supabase (database, storage, sign-in), region ap-south-1, Mumbai, India | Your account and profile data, encrypted photos, encrypted message envelopes | Hosting the app |
| StartMessaging (MSG91 as backup) | Your mobile number and the one-time code | Sending sign-in codes by SMS |
| Google Firebase Cloud Messaging | Push token and the notification | Popup notifications |
| Google Play Billing and RevenueCat | Purchase and subscription status (never your card details) | Fast-Track subscription |
| ZEGOCLOUD | Call audio while a call is on, a random account id, call timing | Voice calls |
| One image-safety service at a time: Microsoft Azure AI Content Safety, OpenAI Moderation or Google Cloud Vision | The photo, for a safety rating only | Screening profile photos |
| Apple (iTunes Search) and Wikipedia / Wikimedia Commons | The words you search for, your IP address | Music taste search and artist pictures |
| GitHub (our public release page) | Your IP address | Telling you about app updates and downloading the on-device safety model |
| Authorities | Only what we hold; never message contents, which we cannot read | When the law requires |

## 9. Where your data is stored

Our database and files are in India (Mumbai). Some providers above (for example Google, Apple, ZEGOCLOUD, RevenueCat, OpenAI and Microsoft) may process the limited data listed on servers outside India. We only send them what is listed in §8. Chat content never leaves your devices unencrypted.

## 10. How long we keep information

| Data | Kept |
|---|---|
| Account, profile, date of birth, music taste | Until you delete your account |
| Policy acceptances | While your account exists, and up to the backup period afterwards |
| Verification selfies | 30 days after the review |
| Undelivered encrypted messages | Until delivered, or at most 30 days |
| Scheduled messages | Until sent, or until you cancel them |
| Message metadata and call history | Until you or the other person unmatches or blocks, or either account is deleted |
| Prompt replies sent with a request | Same as message metadata, or until the request is declined |
| Suggestion history | 90 days |
| Removed photos | Unavailable immediately; deleted from storage within 24 hours |
| Report evidence | 90 days after the report is resolved |
| Moderation decisions and restrictions | As long as the account exists, so repeated problems can be judged fairly |
| Support requests and screenshots | Until you delete your account, or 2 years after the ticket is closed |
| Free-trial record | Trial dates: until you delete your account. The one-way fingerprint: kept to prevent repeat trials |
| Security logs | 1 year |
| Backups | Rolling, up to <FILL: Backup retention> days |

## 11. Your choices and rights

- **Edit or remove** your profile, photos, prompts, music taste and interests at any time. Your date of birth cannot be changed after sign-up; contact voubysupport@gmail.com if it is wrong.
- **Unmatch or block** anyone. This ends the chat for both of you and deletes the conversation data on our servers. We cannot delete copies already on the other person's phone.
- **Two-step verification, devices and sessions:** in *You → Privacy & security* you can turn on an authenticator app, see every signed-in session and device, and remove any of them.
- **Notifications and permissions:** switch popup notifications off in the app, and camera, microphone and photo access off in your phone's settings, at any time.
- **Delete your account** in *Privacy & security*. We delete your profile, photos, date of birth, encryption keys, connections and server-side message data immediately. Backups are overwritten within <FILL: Backup retention> days. Messages already delivered to other people's phones stay on their phones, shown as coming from a deleted account, and they can remove them from their own phone at any time. If you choose a reason for leaving, it is stored without your name or account id.
- **Your rights under the DPDP Act:** you may ask to see what we hold about you, correct it, erase it, withdraw consent, and name someone to act for you. Email voubysupport@gmail.com. We answer within 30 days. If you are unhappy with our answer, write to our Grievance Officer, and then you may approach the Data Protection Board of India.

## 12. Security

- Chat is end-to-end encrypted (§4); photos are individually encrypted (§2);
- encrypted connections (TLS) for everything;
- short-lived sign-in tokens that rotate;
- optional two-step verification;
- access checks on our servers for every request, rate limits and security monitoring;
- screenshot blocking in the Android app.

No system is perfectly secure, and we do not claim otherwise. If we learn of a breach affecting you, we will tell you and the Data Protection Board of India as the law requires.

## 13. Age

Vouby is only for people aged 18 and over. We check your date of birth at sign-up, and our database refuses anyone younger. We remove accounts we find belong to anyone under 18. If you believe someone under 18 is using Vouby, report the profile.

## 14. Changes

When we change this policy in a way that matters, we update it and ask you to review and accept it again in the app before you continue.
