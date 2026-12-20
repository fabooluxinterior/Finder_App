import 'dart:typed_data';

import '../models/access.dart';
import '../models/follow_request.dart';
import '../models/message.dart';
import '../models/plans.dart';
import '../models/scheduled_message.dart';
import '../models/fun_lines.dart';
import '../models/presence.dart';
import '../models/moderation.dart';
import '../models/chat_backup.dart';
import '../models/music_taste.dart';
import '../models/profile.dart';
import '../models/profile_update.dart';
import '../models/security.dart';
import '../models/call_log.dart';
import '../models/voice_call.dart';
import '../models/suggestion.dart';
import '../models/support.dart';
import '../models/vouby_broadcast.dart';

enum OtpChannel { email, phone }

/// Partial profile update. Only the keys present are written; the server
/// validates every value (catalog options, lengths, no contact details).
class ProfilePatch {
  const ProfilePatch(this.fields);
  final Map<String, Object?> fields;

  ProfilePatch merge(ProfilePatch o) => ProfilePatch({...fields, ...o.fields});

  static const fullName = 'full_name';
  static const city = 'city';
  static const bio = 'bio';
  static const occupation = 'occupation';
  static const education = 'education';
  static const heightCm = 'height_cm';
  static const gender = 'gender';
  static const pronouns = 'pronouns';
  static const languages = 'languages';
  static const lifestyle = 'lifestyle_attributes';
  static const interestTags = 'interest_tags';
  static const prompts = 'prompts';
  static const onboardingStage = 'onboarding_stage';
  static const prefAgeMin = 'pref_age_min';
  static const prefAgeMax = 'pref_age_max';
  static const prefGenders = 'pref_genders';
}

/// Catalogue search results for "pick your favorites" (no Spotify login needed).
class MusicSearchResult {
  const MusicSearchResult({this.artists = const [], this.tracks = const []});
  final List<MusicArtist> artists;
  final List<MusicTrack> tracks;
}

enum MusicSyncResult { synced, cached, reauthRequired, disconnected }

/// Everything the UI needs from the server. Implemented by
/// [SupabaseBackend] (production) and [DemoBackend] (offline demo).
abstract class FinderBackend {
  String? get currentUserId;
  Stream<String?> authChanges();

  Future<void> sendOtp(OtpChannel channel, String target);
  Future<void> verifyOtp(OtpChannel channel, String target, String code);

  /// The account's contact email (for notifications only; not verified, not
  /// a sign-in method). Null until one is added.
  Future<String?> contactEmail();
  Future<void> setContactEmail(String email);
  Future<void> signOut();

  // Consent & age
  /// Oldest accepted version across all policies; null if any is missing.
  Future<String?> acceptedPolicyVersion();
  Future<void> recordConsent(String version);
  Future<bool> hasDob();

  /// Stores the (locked) date of birth; returns the server-computed age.
  Future<int> setDob(DateTime dob);

  // Selfie verification
  Future<VerificationStatus> verificationStatus();

  /// Drops the on-device copies of photos that no longer exist on the server (also done live while the app is open).
  Future<void> syncMedia();

  /// The reviewer's decision and typed reason after a selfie was declined or re-verification was asked; null when none.
  Future<VerificationNotice?> verificationNotice();
  Future<VerificationStart> startVerification();
  Future<void> submitVerificationSelfie(String requestId, Uint8List jpeg);

  Future<PublicProfile?> myProfile();
  Future<PrivateProfile> myPrivateProfile();

  // Onboarding & profile builder
  /// Stage 1: community standards acknowledgement (before the profile exists).
  Future<void> acknowledgeStandards(String version);

  /// Stage 2: creates the profile row (needs the DOB first).
  Future<void> createProfile({required String fullName, required String city, required ProfilePatch details});
  Future<void> updateProfile(ProfilePatch patch);

  /// Flags the profile live; throws listing what's missing.
  Future<void> completeOnboarding();

  /// The owner's photo slots in order (including uploads in review).
  Future<List<PhotoSlot>> photoSlots();

  /// Uploads an already-optimised photo (≤100 KB WebP) into the next free
  /// slot, or in place of [replaces]. The replaced photo is deleted.
  Future<ImageUploadStatus> uploadPhoto(Uint8List bytes, {required String mime, String? replaces});
  Future<void> removePhoto(String mediaId);
  Future<void> reorderPhotos(List<String> mediaIds);

  /// Full card for one profile, with shared artists/interests vs. the viewer.
  Future<PublicProfile> profileCard(String userId);

  /// Icebreaker: a reply anchored to one of their prompt answers, sent with a
  /// follow request (chat stays locked until they accept).
  Future<SwipeOutcome> replyToPrompt(String targetId, String promptId, String text);

  // Suggestions
  /// Personalised suggestions computed on the server. [section] is 'main'
  /// ("People you might like") or 'you_may_like'. People already shown today
  /// come back first (a refresh never spends the daily allowance); [exclude]
  /// skips people already on screen when loading more.
  Future<List<Suggestion>> suggestions({String section = 'main', int limit = 10, List<String> exclude = const []});
  Future<SuggestionStatus> suggestionStatus();

  // Profile updates (details introduced after launch; only missing ones)
  Future<List<ProfileUpdate>> profileUpdates();

  /// Records that the prompt was shown (the server spaces prompts 7 days apart).
  Future<void> markProfileUpdateSeen(String key);

  /// Stops asking for an optional detail.
  Future<void> dismissProfileUpdate(String key);

  // Music connector (inactive; Spotify is off, see integrations/spotify_future)
  Future<MusicState> musicState();

  /// Spotify consent page to open in the browser.
  Future<Uri> musicAuthorizeUrl();

  /// Re-imports top artists at most every 12 h (or when [force]d).
  Future<MusicSyncResult> syncMusic({bool force = false});
  Future<void> setArtistVisibility(String artistId, {required bool visible});

  /// Show or hide a whole section on the profile: 'top_tracks' or 'recent'.
  Future<void> setMusicSectionVisibility(String section, {required bool visible});
  Future<void> disconnectMusic();

  /// Search artists and songs without logging in to Spotify.
  Future<MusicSearchResult> searchMusic(String query);

  /// Saves hand-picked favorites (replaces the stored lists). The server looks them up again by id.
  Future<void> saveMusicPicks({required List<MusicArtist> artists, required List<MusicTrack> tracks});

  /// Music Taste: up to 6 favourite artists and 6 songs, shown on the profile. Search runs on the phone ([MusicTasteClient]).
  Future<MusicTaste> musicTasteOf(String userId);
  Future<void> saveMusicTaste(MusicTaste taste);

  // ---- Chat backup: the history is locked on the phone (see ChatBackupCrypto); the server only stores the locked file. ----

  /// When and how big the stored backup is; null when there is none.
  Future<ChatBackupInfo?> chatBackupInfo();

  /// The saved chats on this phone as plain bytes (to be locked before upload), and how many chats they hold.
  Future<({Uint8List bytes, int chats})> exportChatHistory();

  /// Puts a backup's chats back on this phone without losing what is already here. Returns the number of chats restored.
  Future<int> importChatHistory(Uint8List plain);

  Future<void> uploadChatBackup(Uint8List locked, {required int chats});
  Future<Uint8List?> downloadChatBackup();

  Future<List<PublicProfile>> fetchFeed();

  /// Requests are free for everyone; a mutual request is an instant match.
  Future<SwipeOutcome> swipe(String targetId, {required bool follow});

  // Plans: limits, rewind, who viewed you, Incognito and District Spotlight (all enforced on the server).
  Future<PlanLimits> planLimits();

  /// Undoes the latest pass; returns that person's id, or null when there is nothing to undo.
  Future<String?> rewindLastPass();
  Future<void> recordProfileView(String userId);
  Future<List<ProfileViewer>> profileViewers();

  /// Different people who viewed you in the last 24 hours (the badge and the locked teaser).
  Future<int> viewerCount();
  Future<void> setIncognito(bool on);
  Future<SpotlightStatus> spotlightStatus();
  Future<DateTime> activateSpotlight(String district);

  Future<IncomingRequests> incomingRequests();
  Future<void> respondToRequest(String requestId, {required bool accept});
  Future<List<Connection>> connections();

  /// Locked gallery + interests; empty unless connected (enforced by RLS).
  Future<PrivateProfile> privateProfileOf(String userId);

  /// True when chats are end-to-end encrypted (false in offline demo mode).
  bool get isEndToEndEncrypted;

  Stream<List<ChatMessage>> watchMessages(String peerId);
  Future<void> sendText(String peerId, String text, {ReplyRef? replyTo});

  /// Schedules a text or emoji message. The server keeps it (encrypted) and sends it at [at], even if this phone is off.
  Future<void> scheduleMessage(String peerId, String text, DateTime at);
  Future<void> cancelScheduled(String id);

  /// Waiting, sent and failed scheduled messages (optionally for one chat). Also puts delivered ones into the chat.
  Future<List<ScheduledItem>> scheduledMessages({String? peerId});

  /// Disappearing messages for this chat (24 hours, 7 days, 1 month, or off).
  Future<Disappearing> disappearing(String peerId);
  Future<void> setDisappearing(String peerId, int seconds);

  /// Removes this chat's expired messages from the server.
  Future<void> purgeExpired(String peerId);
  Future<void> sendVoice(String peerId, Uint8List aacBytes, {String? localPath, Duration duration});
  Future<void> markThreadRead(String peerId);

  /// A received voice note was played (the sender sees it in Message info).
  Future<void> markListened(String messageId);
  Future<VoicePlayback> voicePlayback(ChatMessage message);

  /// Changes the text of a message you sent. The other person's copy is updated and marked "edited".
  Future<void> editMessage(String peerId, String messageId, String text);

  /// Deletes a message you sent from both phones; "Message deleted" stays in its place.
  Future<void> deleteMessage(String peerId, String messageId);

  /// Removes the messages from this phone only. Works for any message, sent or received.
  Future<void> deleteMessagesForMe(String peerId, List<String> messageIds);

  /// Deletes the messages for both people. Only your own messages sent within [ChatMessage.everyoneWindow].
  Future<void> deleteMessagesForEveryone(String peerId, List<String> messageIds);

  /// Tells the server you are using the app (for "online" / "last seen"). Cheap and rate-limited server side.
  Future<void> touchPresence();

  /// When the other person was last active; null when unknown or not allowed.
  Future<DateTime?> peerLastActive(String peerId);

  /// Last seen plus whether they are in the app right now; null when unknown or not allowed.
  Future<PeerPresence?> peerPresence(String peerId);

  /// Live online / last seen for one person: the current value first, then every change as it happens.
  Stream<PeerPresence?> watchPeerPresence(String peerId);

  /// The fun lines (Malayalam) for new users and the call lock, edited from the dashboard.
  Future<FunLines> funLines();

  /// How many days two people must be connected before calling opens (editable by an admin).
  Future<int> callUnlockDays();

  /// Starts a (demo) call: the server checks the waiting time and rings the other phone with a notification.
  Future<void> startDemoCall(String peerId);

  /// True when real voice calls are available (the demo uses the demo call screen instead).
  bool get liveCalls;

  /// Rings [peerId]; the server checks connection, waiting time, blocks and restrictions. Returns the call id.
  Future<String> callStart(String peerId);

  /// Answers (accept) or declines a ringing call; returns the new state.
  Future<String> callRespond(String callId, bool accept);

  /// Hangs up (or cancels / declines); returns the final state.
  Future<String> callEnd(String callId);

  /// The current state of one of my calls (ringing, accepted, declined, cancelled, missed, ended).
  Future<VoiceCall?> callGet(String callId);

  /// The call that is ringing for me right now, if any.
  Future<VoiceCall?> callIncoming();

  /// Finished voice calls with [peerId], newest first (50 per page; pass the oldest call's time as [before] for the next page).
  Future<List<CallLog>> chatCalls(String peerId, {DateTime? before});

  /// Fires when one of my calls changes (so an open chat shows a call the moment it ends).
  Stream<void> callChanges();

  /// Remembers on this phone that the chat with [peerId] was opened: calls missed until now stop counting as unread.
  Future<void> markCallsSeen(String peerId);

  /// A token for this call's audio room (only issued while the call is live and I am in it).
  Future<CallCredentials> callCredentials(String callId);

  /// Tells the server this phone left the app (screen locked or app closed), so "online" ends at once.
  Future<void> presenceOffline();

  /// Sends a photo, end-to-end encrypted on this device (already compressed
  /// to WebP by the image optimizer). Needs chat access (Vouby Peek or trial).
  Future<void> sendImage(
    String peerId,
    Uint8List webp, {
    required int width,
    required int height,
    bool once = false,
    String? caption,
  });

  /// A "view once" photo was opened: it is wiped from this phone and the sender sees "Opened".
  Future<void> markPhotoViewed(String peerId, String messageId);

  /// Downloads and decrypts a photo message.
  Future<Uint8List> imageBytes(ChatMessage message);

  /// The photo's bytes when they are already on this phone and ready (so the chat can show them without a spinner).
  Uint8List? cachedImageBytes(ChatMessage message);

  /// 60-digit number to compare in person; null when not available.
  Future<String?> safetyNumber(String peerId);

  // Safety
  Future<void> unmatch(String peerId);
  Future<void> blockUser(String peerId);

  /// People you blocked, most recent first.
  Future<List<BlockedUser>> blockedUsers();

  /// Removes the block. The old connection and chat are not restored; a new request is needed.
  Future<void> unblock(String peerId);

  /// [evidence] is decrypted on this device and shared only with explicit consent.
  Future<void> report(String peerId, ReportReason reason, {String? details, List<ChatMessage> evidence, bool block});

  /// Report with a content reference and only the evidence the user selected
  /// and confirmed. Returns the report number (e.g. R-7K3Q9P).
  Future<String> reportWithEvidence(
    String peerId,
    ReportReason reason, {
    String? details,
    String? contentRef,
    ReportEvidence evidence,
    bool block,
  });

  /// The user's own current restriction, if any.
  Future<AccountRestriction?> myRestriction();

  // Access: trial and subscription (decided on the server)
  Future<AccessStatus> accessStatus();

  /// The person's own admin-given Premium, or null. Private to the account owner.
  Future<MyPremium?> myPremium();
  Future<void> markAccessNoticeSeen(String kind);
  Future<List<AppNotification>> notifications();

  /// Every new notification for this account, the moment it is created (for the phone's notification popup).
  Stream<AppNotification> newNotifications();
  Future<void> markNotificationsRead();

  /// Phone popups: this device's push token (a token follows whoever signed in last).
  Future<void> registerPushToken(String token);
  Future<void> unregisterPushToken(String token);

  // Help & support
  /// Email registered on the account (shown prefilled; the server uses its own copy).
  Future<String?> supportEmail();
  Future<SupportTicket> submitSupportTicket({
    required SupportCategory category,
    required String subject,
    required String description,
    Uint8List? screenshotWebp,
    TicketPriority priority = TicketPriority.normal,
    String? botConversationId,
  });

  /// The chatbot's messages and quick replies (edited by admins; changes reach the app at once).
  Future<BotConfig> supportBotConfig();

  /// Questions and answers for Help (search and categories).
  Future<List<FaqEntry>> supportFaqs({SupportCategory? category, String? query});

  /// The best answer to what was typed, with related questions, or null when nothing matches.
  Future<BotAnswer?> supportBotAnswer(String text, {SupportCategory? category});

  /// Keeps the chatbot conversation (returns its id); the last one from the past day can be reopened.
  Future<String> saveBotConversation(String? sessionId, List<Map<String, dynamic>> messages);
  Future<BotConversation?> lastBotConversation();

  Future<void> reopenTicket(String ticketId);
  Future<void> rateTicket(String ticketId, int rating, {String? comment});
  Future<List<TicketEvent>> ticketEvents(String ticketId);
  Future<List<SupportTicket>> myTickets();

  /// The conversation on one ticket: your messages and the team's replies, oldest first.
  Future<List<TicketMessage>> ticketThread(String ticketId);

  /// Adds a follow-up message to a ticket.
  Future<void> replyToTicket(String ticketId, String body);

  // Account security
  Future<List<SessionInfo>> sessions();
  Future<void> revokeSession(String sessionId);
  Future<void> signOutOtherSessions();
  Future<List<DeviceInfo>> devices();

  // Vouby messages sent from the admin dashboard (read-only for people)
  /// Messages delivered to this account, oldest first. [since] limits it to those delivered after that time.
  Future<List<VoubyBroadcastRow>> voubyBroadcasts({DateTime? since});

  /// Records that the message was opened ('open') or its button was tapped ('click'). Best effort.
  Future<void> markVoubyBroadcast(String id, {required bool click});

  /// A short-lived link to the message's image (null when it can't be made).
  Future<String?> voubyBroadcastImageUrl(String path);
  Future<void> revokeDevice(String deviceId);
  Future<MfaState> mfaState();
  Future<TotpEnrollment> enrollTotp();
  Future<void> verifyTotp(String factorId, String code);
  Future<void> removeTotp(String factorId);

  /// Permanently deletes my account. [reason] (found_match, taking_break, not_enjoying, privacy, too_many_notifications,
  /// other, no_answer) and [details] say why; the server keeps them anonymously. The people I chatted with keep the chat
  /// on their phones and are told the account was deleted.
  Future<void> deleteAccount({String? reason, String? details});

  /// Removes a chat with a person whose account was deleted, from this phone and from my list.
  Future<void> removeDeletedChat(String peerId);

  /// "Delete chat": removes the whole conversation with [peerId] from this phone (messages and call lines) and from the chat
  /// list. The other person's copy, the connection itself and anything on the server are not touched, so a new message
  /// starts the chat again.
  Future<void> deleteChat(String peerId);

  // Staff (moderator / admin); every call is authorised server-side.

  /// Fires when requests/connections change (realtime).
  Stream<void> socialChanges();

  /// The other person's live state in this chat (typing, recording audio, sending a photo).
  /// Private to the two of them and never stored.
  Stream<PeerState> watchPeerState(String peerId);
  Future<void> sendPeerState(String peerId, PeerState state);

  /// Fetches any messages waiting for this phone right now (used when the app
  /// comes back to the foreground, as a safety net next to realtime).
  Future<void> syncInbox();

  /// Chat access from the server: paid Vouby Peek (RevenueCat webhook) or
  /// an active trial.
  Future<bool> serverPremium();

  /// 'demo' while the server's closed-testing demo-payment window is open, else 'live'.
  Future<String> paymentsMode();

  /// Demo payment: the server activates Vouby Peek or Vouby Spotlight for 30 days (only in demo
  /// mode; nothing is charged). Throws when demo payments are off.
  Future<void> demoActivatePlan([PlanTier tier = PlanTier.peek]);

  /// What upgrading from Peek to Spotlight costs, from the server's stored prices and recorded payments.
  Future<UpgradeQuote> upgradeQuote();
}
