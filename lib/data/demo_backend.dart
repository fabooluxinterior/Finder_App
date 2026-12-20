import 'package:flutter/foundation.dart' show visibleForTesting;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/config.dart';
import '../core/errors.dart';
import '../core/sanitizer.dart';
import '../models/access.dart';
import '../models/follow_request.dart';
import '../models/message.dart';
import '../models/plans.dart';
import '../features/help/faq_content.dart';
import '../models/scheduled_message.dart';
import '../models/fun_lines.dart';
import '../models/presence.dart';
import '../models/moderation.dart';
import '../models/chat_backup.dart';
import '../models/music_taste.dart';
import 'music_taste_client.dart';
import '../models/profile.dart';
import '../models/profile_update.dart';
import '../models/profile_catalog.dart';
import '../models/profile_completion.dart';
import '../models/suggestion.dart';
import '../models/support.dart';
import '../models/vouby_broadcast.dart';
import '../models/suggestion_scoring.dart';
import '../models/security.dart';
import '../models/call_log.dart';
import '../models/voice_call.dart';
import 'backend.dart';
import 'memory_images.dart';

import 'package:finder_app/integrations/spotify_future/spotify_direct.dart';
import 'package:finder_app/integrations/spotify_future/spotify_future.dart';

import '../security/secure_kv.dart';

/// Fully offline backend used when no Supabase credentials are supplied.
/// Mirrors the server rules (limits, RLS visibility, mutual consent) so the
/// demo behaves like production.
class DemoBackend implements FinderBackend {
  /// [persist]: remember the session and your own profile on this device
  /// (shared preferences / browser storage), so closing the app or going
  /// back never means signing in and setting up again.
  ///
  /// [spotify]: a real Spotify connection (PKCE, straight from the app).
  /// Defaults to one when the build sets SPOTIFY_CLIENT_ID; otherwise
  /// connecting imports sample artists.
  DemoBackend({this.persist = false, SpotifyDirect? spotify, SecureKv? secrets})
    : _spotify =
          spotify ?? (spotifyEnabled && SpotifyDirect.configured ? SpotifyDirect(clientId: SpotifyDirect.envClientId) : null),
      _secrets = secrets ?? (persist ? PlatformSecureKv() : MemorySecureKv()) {
    _seed();
    _seedTaste();
  }

  final SpotifyDirect? _spotify;
  final SecureKv _secrets;
  static const _spotifyKey = 'vouby_demo_spotify_tokens';

  /// Whether connecting uses a real Spotify account.
  bool get realSpotify => _spotify != null;

  final bool persist;
  static const _stateKey = 'vouby_demo_state_v1';

  static const _uuid = Uuid();
  static const meId = 'me';

  final _rand = Random(7);
  final _auth = StreamController<String?>.broadcast();
  final _social = StreamController<void>.broadcast();

  /// Finished voice calls per person (newest last), and when each chat was last opened (calls before that are not unread).
  final _calls = <String, List<CallLog>>{};
  final _callsSeen = <String, DateTime>{};
  final _callCtl = StreamController<void>.broadcast();
  final _threads = <String, List<ChatMessage>>{};
  final _threadCtl = <String, StreamController<List<ChatMessage>>>{};

  String? _uid;
  bool premium = false;

  PublicProfile? _me;
  final PrivateProfile _myPrivate = PrivateProfile.empty;

  final _people = <String, _Seed>{};

  /// (sender, receiver) -> row
  final _swipes = <(String, String), _Swipe>{};

  // ---------------------------------------------------------------- auth ----

  @override
  String? get currentUserId => _uid;

  @override
  Stream<String?> authChanges() async* {
    yield _uid;
    yield* _auth.stream;
  }

  @override
  Future<void> sendOtp(OtpChannel channel, String target) async {
    await _latency();
  }

  @override
  Future<void> verifyOtp(OtpChannel channel, String target, String code) async {
    await _latency();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw const AppException(AppErrorCode.unknown, 'Enter the 6-digit code (any digits work in demo).');
    }
    _uid = meId;
    if (channel == OtpChannel.email) _email = target.trim();
    _auth.add(_uid);
    _persist();
  }

  @override
  Future<String?> contactEmail() async => (_email ?? '').isEmpty ? null : _email;

  @override
  Future<void> setContactEmail(String email) async {
    await _latency();
    final v = email.trim().toLowerCase();
    if (v.length > 254 || !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
      throw const AppException(AppErrorCode.unknown, 'Enter a valid email address.');
    }
    _email = v;
    _persist();
  }

  @override
  Future<void> signOut() async {
    _uid = null;
    try {
      await _secrets.delete(_spotifyKey);
    } catch (_) {}
    _auth.add(null);
    if (persist) {
      try {
        await (await SharedPreferences.getInstance()).remove(_stateKey);
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------- profile ----

  @override
  Future<PublicProfile?> myProfile() async => _me?.copyWith(isPremium: premium);

  @override
  Future<PrivateProfile> myPrivateProfile() async => _myPrivate;

  // ---------------------------------------------------------- persistence ----

  /// Loads the saved session (demo builds only). Call before runApp.
  Future<void> restore() async {
    if (!persist) return;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_stateKey);
      if (raw == null) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      _consentVersion = m['consent'] as String?;
      _trialStart = DateTime.tryParse(m['trialStart'] as String? ?? '');
      _prefsSet = (m['prefsSet'] as bool?) ?? false;
      _noticesSeen.addAll(((m['noticesSeen'] as List?) ?? const []).cast<String>());
      _email = m['email'] as String?;
      _tickets.addAll([
        for (final t in ((m['tickets'] as List?) ?? const []).cast<Map<String, dynamic>>()) SupportTicket.fromJson(t),
      ]);
      _dob = m['dob'] == null ? null : DateTime.parse(m['dob'] as String);
      _standardsAck = (m['standards'] as bool?) ?? false;
      premium = (m['premium'] as bool?) ?? false;
      for (final MapEntry(:key, :value) in ((m['updates'] as Map?) ?? const {}).cast<String, dynamic>().entries) {
        final seen = DateTime.tryParse((value as Map)['seen'] as String? ?? '');
        final dismissed = DateTime.tryParse(value['dismissed'] as String? ?? '');
        if (seen != null) _updateSeen[key] = seen;
        if (dismissed != null) _updateDismissed[key] = dismissed;
      }
      _verification = VerificationStatus.values.firstWhere(
        (v) => v.name == m['verification'],
        orElse: () => VerificationStatus.none,
      );
      _photos
        ..clear()
        ..addAll([
          for (final p in (m['photos'] as List? ?? const []).cast<Map<String, dynamic>>())
            PhotoSlot(mediaId: p['id'] as String, url: MemoryImages.put(base64Decode(p['bytes'] as String))),
        ]);
      final music = m['music'] as Map<String, dynamic>?;
      if (music != null) {
        List<MusicTrack> tracks(String k) => [
          for (final t in (music[k] as List? ?? const []).cast<Map<String, dynamic>>()) MusicTrack.fromJson(t),
        ];
        _music = MusicState(
          status: MusicStatus.values.firstWhere((v) => v.name == music['status'], orElse: () => MusicStatus.active),
          recentScope: (music['recentScope'] as bool?) ?? true,
          syncedAt: DateTime.tryParse(music['synced'] as String? ?? ''),
          artists: [
            for (final a in (music['artists'] as List).cast<Map<String, dynamic>>())
              MusicArtist.fromJson(a).copyWith(visible: (a['visible'] as bool?) ?? true),
          ],
          topTracks: tracks('tracks'),
          recentTracks: tracks('recent'),
          showTopTracks: (music['showTracks'] as bool?) ?? true,
          showRecent: (music['showRecent'] as bool?) ?? true,
        );
      }
      final me = m['me'] as Map<String, dynamic>?;
      if (me != null) {
        _me = _rescore(
          PublicProfile.fromProfileRow({...me, 'photo_urls': _photos.map((p) => p.url).toList()})
              .copyWith(isPremium: premium, isVerified: _verification == VerificationStatus.approved),
        );
      }
      if (m['uid'] == meId) _uid = meId;
    } catch (_) {
      // Corrupt or old state: start fresh.
    }
  }

  bool _saving = false;
  bool _dirty = false;

  /// Writes the session in the background (coalesces bursts of changes).
  void _persist() {
    if (!persist) return;
    _dirty = true;
    if (_saving) return;
    _saving = true;
    Future<void>(() async {
      try {
        while (_dirty) {
          _dirty = false;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_stateKey, jsonEncode(_snapshot()));
        }
      } catch (_) {
      } finally {
        _saving = false;
      }
    });
  }

  Map<String, Object?> _snapshot() {
    final me = _me;
    return {
      'uid': _uid,
      'consent': _consentVersion,
      'trialStart': _trialStart?.toIso8601String(),
      'prefsSet': _prefsSet,
      'noticesSeen': _noticesSeen.toList(),
      'email': _email,
      'tickets': [
        for (final t in _tickets)
          {
            'id': t.id,
            'ticket_no': t.ticketNo,
            'category': t.category.wire,
            'subject': t.subject,
            'description': t.description,
            'status': t.status.wire,
            'created_at': t.createdAt.toUtc().toIso8601String(),
            'updated_at': t.updatedAt.toUtc().toIso8601String(),
            'email': t.email,
            'attachment_path': t.hasAttachment ? 'demo' : null,
            'user_id': t.userId,
          },
      ],
      'dob': _dob?.toIso8601String(),
      'standards': _standardsAck,
      'premium': premium,
      'updates': {
        for (final k in {..._updateSeen.keys, ..._updateDismissed.keys})
          k: {'seen': _updateSeen[k]?.toIso8601String(), 'dismissed': _updateDismissed[k]?.toIso8601String()},
      },
      'verification': _verification.name,
      'photos': [
        for (final p in _photos)
          if (MemoryImages.get(p.url) case final bytes?) {'id': p.mediaId, 'bytes': base64Encode(bytes)},
      ],
      'music': _music.connected
          ? {
              'synced': _music.syncedAt?.toIso8601String(),
              'status': _music.status.name,
              'recentScope': _music.recentScope,
              'artists': [
                for (final a in _music.artists) {...a.toJson(), 'visible': a.visible},
              ],
              'tracks': [for (final t in _music.topTracks) t.toJson()],
              'recent': [for (final t in _music.recentTracks) t.toJson()],
              'showTracks': _music.showTopTracks,
              'showRecent': _music.showRecent,
            }
          : null,
      'me': me == null
          ? null
          : {
              'id': me.id,
              'full_name': me.fullName,
              'age': me.age,
              'city': me.city,
              'bio': me.bio,
              'prompts': [
                for (final p in me.prompts) {...p.toJson(), 'question': p.question},
              ],
              'interest_tags': me.interestTags,
              'occupation': me.occupation,
              'education': me.education,
              'height_cm': me.heightCm,
              'gender': me.gender,
              'pronouns': me.pronouns,
              'languages': me.languages,
              'lifestyle_attributes': me.lifestyle,
              'music_top_artists': [for (final a in me.topArtists) a.toJson()],
              'music_top_tracks': [for (final t in me.topTracks) t.toJson()],
              'music_recent_tracks': [for (final t in me.recentTracks) t.toJson()],
              'music_linked': me.musicLinked,
              'onboarding_stage': me.onboardingStage,
              'pref_age_min': me.prefAgeMin,
              'pref_age_max': me.prefAgeMax,
              'pref_genders': me.prefGenders,
              'is_onboarded': me.isOnboarded,
            },
    };
  }

  // ------------------------------------------------------ profile builder ----

  bool _standardsAck = false;
  final _photos = <PhotoSlot>[];
  var _music = MusicState.disconnected;

  PublicProfile _rescore(PublicProfile p) => p.copyWith(
    completionScore: ProfileCompletion.compute(
      photos: p.photos.length,
      occupation: p.occupation,
      education: p.education,
      lifestyleCount: p.lifestyle.length,
      languages: p.languages.length,
      tags: p.interestTags.length,
      bio: p.bio,
      prompts: p.prompts.length,
      music: p.musicLinked,
    ),
  );

  void _setMe(PublicProfile p) {
    _me = _rescore(p);
    _persist();
  }

  @override
  Future<void> acknowledgeStandards(String version) async {
    await _latency();
    _standardsAck = true;
    _persist();
  }

  void _validate(ProfilePatch patch) {
    for (final k in [ProfilePatch.bio, ProfilePatch.occupation, ProfilePatch.education, ProfilePatch.fullName]) {
      final v = patch.fields[k];
      if (v is String && ContactSanitizer.containsContactInfo(v)) {
        throw const AppException(AppErrorCode.contactInfo, 'Phone numbers, @handles and links are not allowed.');
      }
    }
    final prompts = patch.fields[ProfilePatch.prompts];
    if (prompts is List) {
      for (final e in prompts.cast<Map<String, Object?>>()) {
        final answer = (e['answer'] as String? ?? '').trim();
        if (answer.isEmpty || answer.length > promptAnswerMax) {
          throw const AppException(AppErrorCode.invalidInput, 'Answers are 1 to 150 characters');
        }
        if (ContactSanitizer.containsContactInfo(answer)) {
          throw const AppException(AppErrorCode.contactInfo, 'Answers can’t include phone numbers, handles or links');
        }
      }
    }
  }

  PublicProfile _apply(PublicProfile p, ProfilePatch patch) {
    final f = patch.fields;
    T? v<T>(String k) => f[k] as T?;
    return p.copyWith(
      fullName: v<String>(ProfilePatch.fullName),
      city: v<String>(ProfilePatch.city),
      bio: v<String>(ProfilePatch.bio),
      occupation: v<String>(ProfilePatch.occupation),
      clearOccupation: f.containsKey(ProfilePatch.occupation) && f[ProfilePatch.occupation] == null,
      education: v<String>(ProfilePatch.education),
      clearEducation: f.containsKey(ProfilePatch.education) && f[ProfilePatch.education] == null,
      heightCm: v<int>(ProfilePatch.heightCm),
      clearHeight: f.containsKey(ProfilePatch.heightCm) && f[ProfilePatch.heightCm] == null,
      gender: v<String>(ProfilePatch.gender),
      pronouns: v<String>(ProfilePatch.pronouns),
      clearPronouns: f.containsKey(ProfilePatch.pronouns) && f[ProfilePatch.pronouns] == null,
      languages: (f[ProfilePatch.languages] as List?)?.cast<String>(),
      lifestyle: (f[ProfilePatch.lifestyle] as Map?)?.cast<String, String>(),
      interestTags: (f[ProfilePatch.interestTags] as List?)?.cast<String>(),
      prompts: (f[ProfilePatch.prompts] as List?)?.cast<Map<String, Object?>>().map((e) {
        final id = e['prompt_id'] as String;
        return ProfilePrompt(promptId: id, question: promptById(id)!.question, answer: (e['answer'] as String).trim());
      }).toList(),
      onboardingStage: v<int>(ProfilePatch.onboardingStage),
      prefAgeMin: v<int>(ProfilePatch.prefAgeMin),
      prefAgeMax: v<int>(ProfilePatch.prefAgeMax),
      prefGenders: (f[ProfilePatch.prefGenders] as List?)?.cast<String>(),
    );
  }

  @override
  Future<void> createProfile({required String fullName, required String city, required ProfilePatch details}) async {
    await _latency();
    if (_dob == null) throw const AppException(AppErrorCode.dobRequired, 'Add your date of birth first.');
    _validate(details);
    final base =
        _me ??
        PublicProfile(
          id: meId,
          fullName: fullName,
          age: _ageFrom(_dob!),
          city: city,
          bio: '',
          primaryPhoto: null,
          isPremium: premium,
          isVerified: _verification == VerificationStatus.approved,
        );
    _setMe(_apply(base.copyWith(fullName: fullName, city: city), details));
  }

  @override
  Future<void> updateProfile(ProfilePatch patch) async {
    await _latency();
    final me = _me;
    if (me == null) throw const AppException(AppErrorCode.unknown, 'Create your profile first.');
    _validate(patch);
    if (patch.fields.keys.any(
      (k) => k == ProfilePatch.prefGenders || k == ProfilePatch.prefAgeMin || k == ProfilePatch.prefAgeMax,
    )) {
      _prefsSet = true;
    }
    _setMe(_apply(me, patch));
  }

  @override
  Future<void> completeOnboarding() async {
    await _latency();
    final me = _me;
    if (me == null) throw const AppException(AppErrorCode.unknown, 'Create your profile first.');
    final missing = [
      if (!_standardsAck) 'community_standards',
      if (_dob == null) 'birthdate',
      if (me.gender == null) 'gender',
      if (me.photos.length < photosMin) 'photos',
      if (me.interestTags.length < interestsMin) 'interests',
      if (me.prompts.length < promptsMin) 'prompts',
    ];
    if (missing.isNotEmpty) {
      throw AppException(AppErrorCode.onboardingIncomplete, 'Profile incomplete: ${missing.join(', ')}');
    }
    _setMe(me.copyWith(isOnboarded: true, onboardingStage: 8));
    _startTrialIfEligible();
    _persist();
  }

  void _syncPhotos() {
    final me = _me;
    if (me != null) _setMe(me.copyWith(photos: [for (final p in _photos) p.url]));
  }

  @override
  Future<List<PhotoSlot>> photoSlots() async => List.of(_photos);

  @override
  Future<ImageUploadStatus> uploadPhoto(Uint8List bytes, {required String mime, String? replaces}) async {
    await _latency();
    if (bytes.lengthInBytes > 100 * 1024) {
      throw const AppException(AppErrorCode.imageRejected, 'Photos must be optimised below 100 KB before upload.');
    }
    final slot = PhotoSlot(mediaId: _uuid.v4(), url: MemoryImages.put(bytes));
    final i = replaces == null ? -1 : _photos.indexWhere((p) => p.mediaId == replaces);
    if (i >= 0) {
      MemoryImages.remove(_photos[i].url); // storage hygiene, as on the server
      _photos[i] = slot;
    } else {
      if (_photos.length >= maxPhotoSlots) throw const AppException(AppErrorCode.photoSlotsFull, 'All 6 photo slots are full.');
      _photos.add(slot);
    }
    _syncPhotos();
    return ImageUploadStatus.approved;
  }

  @override
  Future<void> removePhoto(String mediaId) async {
    await _latency();
    final i = _photos.indexWhere((p) => p.mediaId == mediaId);
    if (i < 0) throw const AppException(AppErrorCode.unknown, 'Photo not found');
    // Same rule as the server: an onboarded profile keeps at least four photos.
    if ((_me?.isOnboarded ?? false) && !_photos[i].pending && _photos.where((p) => !p.pending).length - 1 < photosMin) {
      throw const AppException(AppErrorCode.photoMinimum, 'Profiles need 4 photos. Replace this photo instead of removing it.');
    }
    MemoryImages.remove(_photos.removeAt(i).url);
    _syncPhotos();
  }

  @override
  Future<void> reorderPhotos(List<String> mediaIds) async {
    final current = {for (final p in _photos) p.mediaId: p};
    if (mediaIds.length != current.length || !mediaIds.every(current.containsKey) || mediaIds.toSet().length != mediaIds.length) {
      throw const AppException(AppErrorCode.invalidInput, 'Order must contain exactly your current photos');
    }
    _photos
      ..clear()
      ..addAll(mediaIds.map((id) => current[id]!));
    _syncPhotos();
  }

  PublicProfile _withAffinity(PublicProfile p) {
    final mine = _me;
    final myArtists = {for (final a in mine?.topArtists ?? const <MusicArtist>[]) a.id};
    final myTags = {...?mine?.interestTags};
    return p.copyWith(
      sharedArtistIds: [
        for (final a in p.topArtists)
          if (myArtists.contains(a.id)) a.id,
      ],
      sharedInterestCount: p.interestTags.where(myTags.contains).length,
    );
  }

  @override
  Future<PublicProfile> profileCard(String userId) async {
    if (userId == meId) return (await myProfile())!;
    final s = _people[userId];
    if (s == null) throw const AppException(AppErrorCode.notConnected, 'This profile isn’t available.');
    return _withAffinity(s.profile);
  }

  @override
  Future<SwipeOutcome> replyToPrompt(String targetId, String promptId, String text) async {
    final t = text.trim();
    if (t.isEmpty || t.length > promptAnswerMax) {
      throw const AppException(AppErrorCode.invalidInput, 'Replies are 1 to 150 characters');
    }
    if (ContactSanitizer.containsContactInfo(t)) {
      throw const AppException(AppErrorCode.contactInfo, 'Replies can’t include phone numbers, handles or links');
    }
    final seed = _people[targetId];
    if (seed == null || !seed.profile.prompts.any((p) => p.promptId == promptId)) {
      throw const AppException(AppErrorCode.unknown, 'That prompt is no longer on their profile');
    }
    final outcome = await swipe(targetId, follow: true);
    if (outcome == SwipeOutcome.matched) {
      await sendText(targetId, t);
    } else {
      _swipes[(meId, targetId)]
        ?..introPromptId = promptId
        ..introText = t;
    }
    return outcome;
  }

  // --------------------------------------------------------- suggestions ----

  static const suggestionDailyLimit = 50;
  static const suggestionPageMax = 20;
  final _suggestionHistory = <String, ({DateTime shownAt, int score, List<SuggestionReason> reasons, String section})>{};
  final _suggestionsShownByDay = <String, int>{};

  String get _today {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  @override
  Future<List<Suggestion>> suggestions({String section = 'main', int limit = 10, List<String> exclude = const []}) async {
    await _latency();
    final me = _me;
    if (me == null || !me.isOnboarded) return const [];
    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day);
    final cap = limit.clamp(1, suggestionPageMax);
    final weights = section == 'main' ? defaultSuggestionWeights : youMayLikeWeights;

    bool eligible(PublicProfile p) {
      if (_hiddenPendingReview.contains(p.id) || exclude.contains(p.id)) return false;
      if (!prefsMatch(me, p)) return false;
      final mine = _swipes[(meId, p.id)];
      if (mine != null &&
          !(mine.action == 'pass' && now.difference(mine.createdAt) > const Duration(days: AppConfig.passHideDays))) {
        return false;
      }
      final theirs = _swipes[(p.id, meId)];
      return theirs == null || theirs.action == 'follow_requested';
    }

    final out = <Suggestion>[];
    // (a) already shown today in this section: a refresh spends nothing.
    final earlier =
        _suggestionHistory.entries
            .where((e) => e.value.section == section && !e.value.shownAt.isBefore(startOfDay))
            .where((e) => _people[e.key] != null && eligible(_people[e.key]!.profile))
            .toList()
          ..sort((a, b) => b.value.score.compareTo(a.value.score));
    for (final e in earlier.take(cap)) {
      out.add(
        Suggestion(
          profile: _withAffinity(_people[e.key]!.profile),
          compatibility: e.value.score,
          reasons: e.value.reasons,
          section: section,
        ),
      );
    }
    // (b) new people within the daily allowance and outside the repeat window.
    final remaining = suggestionDailyLimit - (_suggestionsShownByDay[_today] ?? 0);
    final room = (cap - out.length).clamp(0, remaining < 0 ? 0 : remaining);
    if (room > 0) {
      final fresh = <(PublicProfile, int, List<SuggestionReason>)>[];
      for (final seed in _people.values) {
        final p = seed.profile;
        if (out.any((x) => x.profile.id == p.id) || !eligible(p)) continue;
        final h = _suggestionHistory[p.id];
        if (h != null && now.difference(h.shownAt) < const Duration(days: 7)) continue;
        final r = scoreSuggestion(me, p, weights: weights);
        fresh.add((p, r.score, r.reasons));
      }
      fresh.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (p, score, reasons) in fresh.take(room)) {
        _suggestionHistory[p.id] = (shownAt: now, score: score, reasons: reasons, section: section);
        out.add(Suggestion(profile: _withAffinity(p), compatibility: score, reasons: reasons, section: section));
      }
      _suggestionsShownByDay[_today] = (_suggestionsShownByDay[_today] ?? 0) + fresh.take(room).length;
    }
    return out;
  }

  @override
  Future<SuggestionStatus> suggestionStatus() async {
    final shown = _suggestionsShownByDay[_today] ?? 0;
    final now = DateTime.now();
    return SuggestionStatus(
      dailyLimit: suggestionDailyLimit,
      shownToday: shown,
      remaining: (suggestionDailyLimit - shown).clamp(0, suggestionDailyLimit),
      resetsAt: DateTime(now.year, now.month, now.day + 1),
    );
  }

  // ----------------------------------------------------- profile updates ----

  /// Same registry and rule as the server (profile_requirements +
  /// requirement_missing): only details this user is missing are asked for.
  static const profileUpdateRegistry = [
    ProfileUpdate(key: 'occupation', label: 'Profession', description: 'Add what you do so people have more to talk about.'),
    ProfileUpdate(
      key: 'discovery_prefs',
      label: 'Who you’d like to meet',
      description: 'Choose who you’re interested in and an age range.',
      form: 'discovery',
    ),
    ProfileUpdate(
      key: 'email',
      label: 'Email address',
      description: 'Add an email so we can reach you about your account and support tickets.',
      form: 'email',
    ),
  ];

  /// Same as profiles.prefs_set_at (stamped when preferences are saved).
  bool _prefsSet = false;
  static const profileUpdateSpacing = Duration(days: 7);

  final _updateSeen = <String, DateTime>{};
  final _updateDismissed = <String, DateTime>{};

  bool _missing(String key) => switch (key) {
    'occupation' => (_me?.occupation ?? '').trim().isEmpty,
    'discovery_prefs' =>
      !_prefsSet && (_me?.prefGenders.isEmpty ?? true) && (_me?.prefAgeMin ?? 18) == 18 && (_me?.prefAgeMax ?? 60) == 60,
    'email' => (_email ?? '').isEmpty,
    _ => false,
  };

  @override
  Future<List<ProfileUpdate>> profileUpdates() async {
    if (_me == null) return const [];
    final now = DateTime.now();
    return [
      for (final r in profileUpdateRegistry)
        if (_missing(r.key))
          ProfileUpdate(
            key: r.key,
            label: r.label,
            description: r.description,
            form: r.form,
            level: r.level,
            gatedFeature: r.gatedFeature,
            showPrompt:
                (!_updateDismissed.containsKey(r.key) || !r.optional) &&
                (_updateSeen[r.key] == null || now.difference(_updateSeen[r.key]!) >= profileUpdateSpacing),
          ),
    ];
  }

  @override
  Future<void> markProfileUpdateSeen(String key) async {
    if (!profileUpdateRegistry.any((r) => r.key == key)) {
      throw const AppException(AppErrorCode.invalidInput, 'Unknown profile update');
    }
    _updateSeen[key] = DateTime.now();
    _persist();
  }

  @override
  Future<void> dismissProfileUpdate(String key) async {
    final r = profileUpdateRegistry.where((r) => r.key == key).firstOrNull;
    if (r == null || !r.optional) throw const AppException(AppErrorCode.invalidInput, 'This detail can’t be skipped');
    _updateSeen[key] = _updateDismissed[key] = DateTime.now();
    _persist();
  }

  // -------------------------------------------------------------- music ----

  static const _demoArtists = [
    MusicArtist(id: 'demoSushinShyam01', name: 'Sushin Shyam', genres: ['malayalam indie', 'film score']),
    MusicArtist(id: 'demoWhenChaiMet01', name: 'When Chai Met Toast', genres: ['indian indie', 'folk pop']),
    MusicArtist(id: 'demoPrateekKuhad1', name: 'Prateek Kuhad', genres: ['indian singer-songwriter']),
    MusicArtist(id: 'demoARRahman00001', name: 'A. R. Rahman', genres: ['filmi', 'tamil']),
    MusicArtist(id: 'demoThaikkudam001', name: 'Thaikkudam Bridge', genres: ['malayalam rock', 'fusion']),
    MusicArtist(id: 'demoHanumankind01', name: 'Hanumankind', genres: ['indian hip hop']),
    MusicArtist(id: 'demoAnirudhRavi01', name: 'Anirudh Ravichander', genres: ['tamil pop', 'filmi']),
    MusicArtist(id: 'demoShreyaGhosh01', name: 'Shreya Ghoshal', genres: ['filmi']),
  ];

  /// Sample tracks for the offline demo (no Spotify there). Titles are
  /// placeholders, not real songs.
  static const _demoTrackTitles = [
    ('Evening Ferry', 'Sushin Shyam'),
    ('Monsoon Window', 'When Chai Met Toast'),
    ('Quiet Streets', 'Prateek Kuhad'),
    ('Backwater Lights', 'Thaikkudam Bridge'),
    ('Night Bus', 'Hanumankind'),
    ('Small Hours', 'Prateek Kuhad'),
    ('Filter Coffee Song', 'Sushin Shyam'),
    ('Old Harbour', 'A. R. Rahman'),
  ];

  static List<MusicTrack> demoTopTracks([List<String>? onlyArtists]) {
    final picked = [
      for (final (i, (title, artist)) in _demoTrackTitles.indexed)
        if (onlyArtists == null || onlyArtists.contains(artist)) (i, title, artist),
    ];
    // Ranks are 1..n, as in a real Spotify top-tracks list.
    return [
      for (final (n, (i, title, artist)) in picked.indexed)
        MusicTrack(id: 'demoTrack${i.toString().padLeft(8, '0')}', name: title, artists: [artist], rank: n + 1),
    ];
  }

  static List<MusicTrack> demoRecent(DateTime now) => [
    for (final (i, m) in [10, 42, 95, 180, 300, 1500].indexed)
      MusicTrack(
        id: 'demoRecent${i.toString().padLeft(8, '0')}',
        name: _demoTrackTitles[(i * 3) % _demoTrackTitles.length].$1,
        artists: [_demoTrackTitles[(i * 3) % _demoTrackTitles.length].$2],
        playedAt: now.subtract(Duration(minutes: m)),
      ),
  ];

  void _publishMusic() {
    final me = _me;
    if (me == null) return;
    _setMe(
      me.copyWith(
        musicLinked: _music.connected,
        topArtists: _music.artists.where((a) => a.visible).toList(),
        topTracks: _music.showTopTracks ? _music.topTracks : const [],
        recentTracks: _music.showRecent ? _music.recentTracks : const [],
      ),
    );
  }

  @override
  Future<void> setMusicSectionVisibility(String section, {required bool visible}) async {
    if (!_music.connected) throw const AppException(AppErrorCode.unknown, 'Spotify isn’t connected');
    _music = switch (section) {
      'top_tracks' => _music.copyWith(showTopTracks: visible),
      'recent' => _music.copyWith(showRecent: visible),
      _ => throw const AppException(AppErrorCode.invalidInput, 'Unknown section'),
    };
    _publishMusic();
  }

  @override
  Future<MusicState> musicState() async => _music;

  /// With a Spotify client ID: the real consent flow, then an import from
  /// the person's own account. Without one: a sample list.
  @override
  Future<Uri> musicAuthorizeUrl() async {
    final sp = _spotify;
    if (sp == null) {
      await _latency();
      _music = MusicState(
        status: MusicStatus.active,
        artists: _demoArtists,
        syncedAt: DateTime.now(),
        topTracks: demoTopTracks(),
        recentTracks: demoRecent(DateTime.now()),
      );
      _publishMusic();
      return Uri.parse('vouby-demo://music-connected');
    }
    final tokens = await sp.connect();
    await _saveTokens(tokens);
    await _importSpotify(sp, tokens);
    return Uri.parse('vouby-demo://music-connected');
  }

  Future<void> _saveTokens(SpotifyTokens t) =>
      _secrets.write(_spotifyKey, jsonEncode({'a': t.access, 'r': t.refresh, 'e': t.expiresAt.toIso8601String(), 's': t.scope}));

  Future<SpotifyTokens?> _loadTokens() async {
    try {
      final raw = await _secrets.read(_spotifyKey);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return SpotifyTokens(
        access: m['a'] as String,
        refresh: m['r'] as String,
        expiresAt: DateTime.parse(m['e'] as String),
        scope: m['s'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _importSpotify(SpotifyDirect sp, SpotifyTokens tokens) async {
    final data = await sp.importAll(tokens.access);
    final hidden = {
      for (final a in _music.artists)
        if (!a.visible) a.id,
    };
    _music = MusicState(
      status: MusicStatus.active,
      artists: [for (final a in data.artists) a.copyWith(visible: !hidden.contains(a.id))],
      syncedAt: DateTime.now(),
      topTracks: data.tracks,
      recentTracks: data.recent ?? _music.recentTracks,
      showTopTracks: _music.connected ? _music.showTopTracks : true,
      showRecent: _music.connected ? _music.showRecent : true,
      recentScope: data.recent != null,
    );
    _publishMusic();
  }

  /// Real Spotify: refreshes at most hourly (or when [force]d).
  @override
  Future<MusicSyncResult> syncMusic({bool force = false}) async {
    if (!_music.connected) return MusicSyncResult.disconnected;
    final sp = _spotify;
    if (sp == null) return MusicSyncResult.cached;
    final synced = _music.syncedAt;
    if (!force && synced != null && DateTime.now().difference(synced) < const Duration(hours: 1)) {
      return MusicSyncResult.cached;
    }
    var tokens = await _loadTokens();
    if (tokens == null) return _needsReauth();
    try {
      if (tokens.expired) {
        tokens = await sp.refresh(tokens);
        await _saveTokens(tokens);
      }
      await _importSpotify(sp, tokens);
      return MusicSyncResult.synced;
    } on SpotifyReauthRequired {
      return _needsReauth();
    }
  }

  MusicSyncResult _needsReauth() {
    _music = _music.copyWith(status: MusicStatus.reauthRequired);
    _persist();
    return MusicSyncResult.reauthRequired;
  }

  // ---- Chat backup (demo: kept in memory only) ----
  Uint8List? _backupBytes;
  ChatBackupInfo? _backupInfo;

  @override
  Future<ChatBackupInfo?> chatBackupInfo() async => _backupInfo;

  @override
  Future<({Uint8List bytes, int chats})> exportChatHistory() async {
    final chats = _swipes.values.where((s) => s.action == 'accepted').length.clamp(0, 6);
    return (bytes: Uint8List.fromList(utf8.encode(jsonEncode({'v': 1, 'entries': <String, String>{}}))), chats: chats);
  }

  @override
  Future<int> importChatHistory(Uint8List plain) async => _backupInfo?.chats ?? 0;

  @override
  Future<void> uploadChatBackup(Uint8List locked, {required int chats}) async {
    await _latency();
    _backupBytes = locked;
    _backupInfo = ChatBackupInfo(updatedAt: DateTime.now(), bytes: locked.length, chats: chats);
  }

  @override
  Future<Uint8List?> downloadChatBackup() async => _backupBytes;

  final Map<String, MusicTaste> _taste = {};

  /// Demo people's Music Taste. Song names are real; the covers are looked up on Apple Music (same as the real app) when the demo
  /// runs on a phone, and show coloured tiles when offline.
  static const _dSongs = <(String, String)>[
    ('Kaun Tujhe', 'Palak Muchhal'),
    ('Aaromale', 'A. R. Rahman'),
    ('Blinding Lights', 'The Weeknd'),
    ('Pavizha Mazha', 'Vidhu Prathap'),
    ('Tum Hi Ho', 'Arijit Singh'),
    ('Kesariya', 'Arijit Singh'),
    ('Enjoy Enjaami', 'Dhee'),
    ('Jimikki Kammal', 'Vineeth Sreenivasan'),
    ('Shape of You', 'Ed Sheeran'),
    ('Levitating', 'Dua Lipa'),
    ('Perfect', 'Ed Sheeran'),
    ('Believer', 'Imagine Dragons'),
  ];

  /// Which songs (indexes into [_dSongs]) each of the first ten demo people picked, and mine. Overlaps are deliberate so the
  /// "N shared" tag and glow show on several cards.
  static const _dPicks = <List<int>>[
    [0, 1, 2, 3], // Ananya: shares 3 with me
    [0, 1, 8, 9], // Arjun: 2
    [4, 5, 6], // Meera: none
    [2, 10, 11], // Rahul: 1
    [0, 1, 2], // Diya: all 3
    [7, 6, 5, 4], // Nikhil: none
    [1, 3, 10], // Sneha: 1
    [8, 9, 10, 11, 0], // Aditya: 1
    [3, 7, 2, 1], // Fathima: 2
    [11, 5, 4, 6], // Vishnu: none
  ];

  void _seedTaste() {
    final ids = _people.keys.toList();
    MusicTaste of(List<int> idx) => MusicTaste(
      songs: [for (final i in idx) TasteSong(id: 'demo-song-$i', name: _dSongs[i].$1, artist: _dSongs[i].$2)],
    );
    for (var i = 0; i < _dPicks.length && i < ids.length; i++) {
      _taste[ids[i]] = of(_dPicks[i]);
    }
    if (persist) _taste[meId] = of(const [0, 1, 2]); // phone demo only, so the shared glow shows at once
  }

  final Map<String, Future<String?>> _artJobs = {};
  MusicTasteClient? _artClient;

  Future<String?> _artFor(TasteSong s) => _artJobs.putIfAbsent(s.id, () async {
    try {
      final r = await (_artClient ??= MusicTasteClient()).searchSongs('${s.name} ${s.artist}');
      return r.isEmpty ? null : r.first.art;
    } catch (_) {
      _artJobs.remove(s.id);
      return null;
    }
  });

  @override
  Future<MusicTaste> musicTasteOf(String userId) async {
    final t = _taste[userId] ?? MusicTaste.empty;
    if (!persist || t.songs.isEmpty || t.songs.every((x) => x.art != null || !x.id.startsWith('demo-song-'))) return t;
    final songs = [
      for (final x in t.songs)
        if (x.art == null && x.id.startsWith('demo-song-'))
          TasteSong(
            id: x.id,
            name: x.name,
            artist: x.artist,
            art: await _artFor(x).timeout(const Duration(seconds: 6), onTimeout: () => null),
          )
        else
          x,
    ];
    return MusicTaste(artists: t.artists, songs: songs);
  }

  @override
  Future<void> saveMusicTaste(MusicTaste taste) async {
    await _latency();
    final me = _me;
    if (me == null) return;
    _taste[me.id] = MusicTaste(
      artists: taste.artists.take(MusicTaste.maxPerList).toList(),
      songs: taste.songs.take(MusicTaste.maxPerList).toList(),
    );
    _me = _rescore(me.copyWith(musicLinked: _taste[me.id]!.isNotEmpty || me.musicLinked));
  }

  @override
  Future<MusicSearchResult> searchMusic(String query) async {
    await _latency();
    final q = query.trim().toLowerCase();
    if (q.length < 2) return const MusicSearchResult();
    return MusicSearchResult(
      artists: [
        for (final a in _demoArtists)
          if (a.name.toLowerCase().contains(q)) a,
      ],
      tracks: [
        for (final t in demoTopTracks())
          if (t.name.toLowerCase().contains(q) || t.artistLine.toLowerCase().contains(q)) t,
      ],
    );
  }

  @override
  Future<void> saveMusicPicks({required List<MusicArtist> artists, required List<MusicTrack> tracks}) async {
    await _latency();
    _music = MusicState(
      status: MusicStatus.active,
      artists: artists.take(10).toList(),
      syncedAt: DateTime.now(),
      topTracks: [
        for (final (i, t) in tracks.take(10).indexed)
          MusicTrack(id: t.id, name: t.name, artists: t.artists, image: t.image, rank: i + 1),
      ],
      recentTracks: const [],
    );
    _publishMusic();
  }

  @override
  Future<void> setArtistVisibility(String artistId, {required bool visible}) async {
    if (!_music.artists.any((a) => a.id == artistId)) throw const AppException(AppErrorCode.unknown, 'Artist not found');
    _music = _music.copyWith(artists: [for (final a in _music.artists) a.id == artistId ? a.copyWith(visible: visible) : a]);
    _publishMusic();
  }

  @override
  Future<void> disconnectMusic() async {
    await _latency();
    await _secrets.delete(_spotifyKey);
    _music = MusicState.disconnected;
    _publishMusic();
  }

  @override
  Future<PrivateProfile> privateProfileOf(String userId) async {
    if (userId == meId) return _myPrivate;
    // Open profiles: every signed-in user sees the full gallery and interests.
    final s = _people[userId]!;
    return PrivateProfile(interests: s.profile.interestTags, gallery: s.profile.photos.skip(1).toList());
  }

  // ---------------------------------------------------------------- deck ----

  @override
  Future<List<PublicProfile>> fetchFeed() async {
    await _latency();
    final now = DateTime.now();
    final myCity = _me?.city.toLowerCase();
    // Same rule as the server: only who your Discovery preferences allow (genders; empty = everyone) and the age range.
    final me = _me;
    final wantGenders = me?.prefGenders ?? const <String>[];
    final minAge = me?.prefAgeMin ?? 18;
    final maxAge = me?.prefAgeMax ?? 99;
    final list = _people.values.where((s) {
      if (_hiddenPendingReview.contains(s.profile.id)) return false;
      if (wantGenders.isNotEmpty && !wantGenders.contains(s.profile.gender)) return false;
      if (s.profile.age < minAge || s.profile.age > maxAge) return false;
      final mine = _swipes[(meId, s.profile.id)];
      if (mine != null &&
          !(mine.action == 'pass' && now.difference(mine.createdAt) > const Duration(days: AppConfig.passHideDays))) {
        return false;
      }
      final theirs = _swipes[(s.profile.id, meId)];
      return theirs == null || theirs.action == 'follow_requested';
    }).toList();

    int rank(_Seed s) {
      final sameCity = s.profile.city.toLowerCase() == myCity;
      if (s.profile.isPremium && sameCity) return 0; // Kerala City Boost
      if (sameCity) return 1;
      if (_swipes[(s.profile.id, meId)] != null) return 2;
      return 3;
    }

    list.sort((a, b) => rank(a).compareTo(rank(b)));
    return list.map((s) => _withAffinity(s.profile)).toList();
  }

  // ---------------------------------------------------------------- plans ----

  PlanTier get _demoTier =>
      premium ? (_demoSpotlightPlan ? PlanTier.spotlight : PlanTier.peek) : (_trialActive ? PlanTier.peek : PlanTier.free);
  bool _demoSpotlightPlan = false;

  /// Demo only: pretend to hold Vouby Spotlight instead of Vouby Peek.
  void demoUseSpotlightPlan(bool on) => _demoSpotlightPlan = on;
  int _swipesToday = 0;
  int _rewindsUsed = 0;
  bool _incognito = false;
  String? _lastPassId;
  DateTime? _spotlightUntil;
  String? _spotlightDistrict;
  int _spotlightsUsed = 0;

  int get _rewindLimit => switch (_demoTier) {
    PlanTier.spotlight => 50,
    PlanTier.peek => 15,
    PlanTier.free => 3,
  };

  @override
  Future<PlanLimits> planLimits() async {
    final t = _demoTier;
    return PlanLimits(
      tier: t,
      swipesLeft: t == PlanTier.free ? (freeSwipesPerDay - _swipesToday).clamp(0, freeSwipesPerDay) : null,
      rewindsLeft: (_rewindLimit - _rewindsUsed).clamp(0, 99),
      rewindsLimit: _rewindLimit,
      spotlightsLeft:
          ((t == PlanTier.spotlight
                      ? 4
                      : t == PlanTier.peek
                      ? 2
                      : 0) -
                  _spotlightsUsed)
              .clamp(0, 9),
      notesLeft: t == PlanTier.free ? 0 : 1,
      incognito: _incognito && t == PlanTier.spotlight,
    );
  }

  @override
  Future<String?> rewindLastPass() async {
    if (_rewindsUsed >= _rewindLimit) {
      throw const AppException(AppErrorCode.limitReached, 'No rewinds left this month.');
    }
    final id = _lastPassId;
    if (id == null) return null;
    _swipes.remove((meId, id));
    _lastPassId = null;
    _rewindsUsed++;
    return id;
  }

  @override
  Future<void> recordProfileView(String userId) async {}

  @override
  Future<List<ProfileViewer>> profileViewers() async {
    final t = _demoTier;
    final now = DateTime.now();
    final people = _people.values.where((s) => s.profile.id != meId).take(5).toList();
    return [
      for (var i = 0; i < people.length; i++)
        ProfileViewer(
          id: t == PlanTier.free ? '' : people[i].profile.id,
          preview: t == PlanTier.free,
          occupation: people[i].profile.occupation ?? '',
          name: people[i].profile.fullName,
          age: people[i].profile.age,
          city: people[i].profile.city,
          photoUrl: people[i].profile.photos.isEmpty ? null : people[i].profile.photos.first,
          verified: people[i].profile.isVerified,
          viewCount: t == PlanTier.spotlight ? (i % 3) + 1 : 1,
          lastViewedAt: now.subtract(Duration(minutes: 12 + i * 90)),
        ),
    ];
  }

  @override
  Future<int> viewerCount() async => 5;

  @override
  Future<void> setIncognito(bool on) async {
    if (on && _demoTier != PlanTier.spotlight) {
      throw const AppException(AppErrorCode.planRequired, 'Incognito needs Vouby Spotlight.');
    }
    _incognito = on;
  }

  @override
  Future<SpotlightStatus> spotlightStatus() async {
    final t = _demoTier;
    final until = _spotlightUntil;
    final running = until != null && until.isAfter(DateTime.now());
    return SpotlightStatus(
      tier: t,
      liveDistricts: const ['Kochi'],
      used: _spotlightsUsed,
      monthlyLimit: t == PlanTier.spotlight ? 4 : (t == PlanTier.peek ? 2 : 0),
      activeDistrict: running ? _spotlightDistrict : null,
      activeUntil: running ? until : null,
    );
  }

  @override
  Future<DateTime> activateSpotlight(String district) async {
    final t = _demoTier;
    if (t == PlanTier.free) {
      throw const AppException(AppErrorCode.planRequired, 'District Spotlight needs Vouby Peek or Vouby Spotlight.');
    }
    if (_spotlightsUsed >= (t == PlanTier.spotlight ? 4 : 2)) {
      throw const AppException(AppErrorCode.limitReached, 'No Spotlights left this month.');
    }
    _spotlightsUsed++;
    _spotlightDistrict = district;
    return _spotlightUntil = DateTime.now().add(const Duration(minutes: 30));
  }

  @override
  Future<SwipeOutcome> swipe(String targetId, {required bool follow}) async {
    if (_demoTier == PlanTier.free) {
      if (_swipesToday >= freeSwipesPerDay) {
        throw const AppException(AppErrorCode.limitReached, 'You’re out of swipes for today. They reset at midnight.');
      }
      _swipesToday++;
    }
    if (!follow) _lastPassId = targetId;
    final existing = _swipes[(meId, targetId)];
    if (existing != null && existing.action == 'pass') _swipes.remove((meId, targetId));

    if (!follow) {
      _swipes[(meId, targetId)] = _Swipe(meId, targetId, 'pass');
      return SwipeOutcome.passed;
    }

    final reverse = _swipes[(targetId, meId)];
    if (reverse != null && reverse.action == 'follow_requested') {
      reverse.action = 'accepted';
      reverse.respondedAt = DateTime.now();
      _social.add(null);
      return SwipeOutcome.matched;
    }

    final row = _Swipe(meId, targetId, 'follow_requested');
    _swipes[(meId, targetId)] = row;

    // Simulate the other person reviewing the request.
    final seed = _people[targetId];
    if (seed != null && seed.acceptsFollows) {
      Timer(Duration(seconds: 4 + _rand.nextInt(4)), () {
        if (row.action != 'follow_requested') return;
        row.action = 'accepted';
        row.respondedAt = DateTime.now();
        _social.add(null);
        _scheduleReply(targetId, delay: const Duration(seconds: 3), opener: true);
      });
    }
    return SwipeOutcome.requested;
  }

  // ------------------------------------------------------------ requests ----

  @override
  Future<IncomingRequests> incomingRequests() async {
    await _latency();
    final pending = _swipes.values.where((s) => s.receiver == meId && s.action == 'follow_requested').toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return IncomingRequests(
      count: pending.length,
      // Same rule as the RLS policy: identities only for Vouby Peek members.
      requests: _hasAccess
          ? [
              for (final s in pending)
                FollowRequest(
                  id: s.id,
                  sender: _withAffinity(_people[s.sender]!.profile),
                  createdAt: s.createdAt,
                  introPromptId: s.introPromptId,
                  introText: s.introText,
                ),
            ]
          : const [],
    );
  }

  @override
  Future<void> respondToRequest(String requestId, {required bool accept}) async {
    if (!_hasAccess) throw const AppException(AppErrorCode.subscriptionRequired, 'Seeing requests is part of Vouby Peek');
    final row = _swipes.values.firstWhere(
      (s) => s.id == requestId && s.receiver == meId && s.action == 'follow_requested',
      orElse: () => throw const AppException(AppErrorCode.unknown, 'Request not found'),
    );
    row.action = accept ? 'accepted' : 'rejected';
    row.respondedAt = DateTime.now();
    _social.add(null);
    if (accept) _scheduleReply(row.sender, delay: const Duration(seconds: 2), opener: true);
  }

  @override
  Future<List<Connection>> connections() async {
    final rows = _swipes.values.where((s) => s.action == 'accepted' && (s.sender == meId || s.receiver == meId)).toList()
      ..sort((a, b) => (b.respondedAt ?? b.createdAt).compareTo(a.respondedAt ?? a.createdAt));
    final live = [
      for (final r in rows)
        () {
          final peer = r.sender == meId ? r.receiver : r.sender;
          final thread = _threads[peer] ?? const [];
          final last = thread.isEmpty ? null : thread.last;
          return Connection(
            profile: _people[peer]!.profile,
            connectedAt: r.respondedAt ?? r.createdAt,
            lastAt: last?.createdAt,
            iFollow: r.sender == meId,
            followsMe: r.sender != meId,
            lastMessage: last == null
                ? null
                : (last.isImage
                      ? '📷 Photo'
                      : last.isVoice
                      ? '🎤 Voice note'
                      : last.deleted
                      ? 'Message deleted'
                      : last.content),
            unread: thread.where((m) => m.receiverId == meId && !m.isRead).length,
            introPromptId: r.introPromptId,
            introText: r.introText,
            introFromMe: r.sender == meId,
          ).withCalls(CallSummary.of(_calls[peer] ?? const [], _callsSeen[peer]));
        }(),
    ];
    // Chats with people who deleted their account stay (their history is already here).
    for (final id in _deletedPeers) {
      final thread = _threads[id] ?? const <ChatMessage>[];
      if (thread.isEmpty) continue;
      final last = thread.last;
      live.add(
        Connection(
          profile: PublicProfile.deleted(id, name: _people[id]?.profile.firstName),
          connectedAt: last.createdAt,
          lastAt: last.createdAt,
          lastMessage: last.isImage
              ? '📷 Photo'
              : last.isVoice
              ? '🎤 Voice note'
              : last.deleted
              ? 'Message deleted'
              : last.content,
          unread: thread.where((m) => m.receiverId == meId && !m.isRead).length,
        ),
      );
    }
    return live;
  }

  @override
  Stream<void> socialChanges() => _social.stream;

  final _peerStates = <String, StreamController<PeerState>>{};

  @override
  Stream<PeerState> watchPeerState(String peerId) =>
      _peerStates.putIfAbsent(peerId, () => StreamController<PeerState>.broadcast()).stream;

  @override
  Future<void> sendPeerState(String peerId, PeerState state) async {}

  @override
  Future<void> syncInbox() async {}

  @override
  Future<bool> serverPremium() async => _hasAccess;

  @override
  Future<String> paymentsMode() async => 'demo';

  @override
  Future<void> demoActivatePlan([PlanTier tier = PlanTier.peek]) async {
    await _latency();
    // Same rules as the server: already on this plan, or on Spotlight and asking for Peek, changes nothing.
    if (premium && (_demoSpotlightPlan || tier == PlanTier.peek)) return;
    if (tier == PlanTier.peek) _peekPaid = peekMonthlyRupees;
    demoUseSpotlightPlan(tier == PlanTier.spotlight);
    setPremium(true);
  }

  num? _peekPaid;

  @override
  Future<UpgradeQuote> upgradeQuote() async {
    await _latency();
    final cur = !premium ? 'none' : (_demoSpotlightPlan ? 'spotlight' : 'peek');
    final paid = cur == 'peek' ? (_peekPaid ?? peekMonthlyRupees) : 0;
    return UpgradeQuote(
      currentTier: cur,
      eligiblePaid: paid,
      canUpgrade: cur == 'peek',
      reason: cur == 'spotlight' ? 'ALREADY_SPOTLIGHT' : (cur == 'none' ? 'NO_PLAN' : null),
      planEndsAt: cur == 'none' ? null : DateTime.now().add(const Duration(days: 30)),
    );
  }

  // -------------------------------------------------------------- access ----

  /// Demo trial: starts when setup finishes (a demo account is always new),
  /// lasts exactly 168 hours, once per demo install.
  DateTime? _trialStart;
  final _noticesSeen = <String>{};
  final _notes = <AppNotification>[];
  int _noteId = 0;

  DateTime? get _trialEnd => _trialStart?.add(trialLength);
  bool get _trialActive => _trialEnd != null && DateTime.now().isBefore(_trialEnd!);
  bool get _hasAccess => premium || _trialActive;

  void _notify(String kind, String title, String body) {
    _notes.insert(0, AppNotification(id: ++_noteId, kind: kind, title: title, body: body, createdAt: DateTime.now()));
  }

  /// Test helper: a notification as the server would create it.
  void addNotificationForTest(String kind, String title, String body) => _notify(kind, title, body);

  void _startTrialIfEligible() {
    if (_trialStart != null || premium) return;
    _trialStart = DateTime.now();
    _notify(
      'trial_started',
      'Your 7-day free trial has started',
      'See who sent you requests and chat with your connections. Nothing is charged automatically.',
    );
  }

  /// Demo only: move the trial clock (to show reminders and expiry).
  void debugShiftTrial(Duration ago) {
    _trialStart = DateTime.now().subtract(ago);
    _persist();
    _social.add(null);
  }

  @override
  Future<AccessStatus> accessStatus() async {
    final end = _trialEnd;
    final now = DateTime.now();
    String? notice;
    if (!premium && end != null) {
      if (_trialActive && end.difference(now) <= const Duration(hours: 24) && !_noticesSeen.contains('trial_24h')) {
        notice = 'trial_24h';
      } else if (!_trialActive && !_noticesSeen.contains('trial_ended')) {
        notice = 'trial_ended';
      }
    }
    return AccessStatus(
      plan: premium ? AccessPlan.peek : (_trialActive ? AccessPlan.trial : AccessPlan.free),
      trialStartedAt: _trialStart,
      trialEndsAt: end,
      trialUsed: _trialStart != null,
      notice: notice,
    );
  }

  MyPremium? _comp;

  /// Demo/test helper: what the admin dashboard would do (give or take away complimentary Premium).
  @visibleForTesting
  void setComplimentaryPremium(MyPremium? value) {
    _comp = value;
    _social.add(null);
  }

  @override
  Future<MyPremium?> myPremium() async {
    final c = _comp;
    return c != null && c.isActive(DateTime.now()) ? c : null;
  }

  @override
  Future<void> markAccessNoticeSeen(String kind) async {
    if (kind != 'trial_24h' && kind != 'trial_ended') throw const AppException(AppErrorCode.invalidInput, 'Unknown notice');
    _noticesSeen.add(kind);
    _persist();
  }

  @override
  Future<List<AppNotification>> notifications() async => List.unmodifiable(_notes);

  @override
  Stream<AppNotification> newNotifications() => const Stream.empty();

  @override
  Future<void> registerPushToken(String token) async {}

  @override
  Future<void> unregisterPushToken(String token) async {}

  @override
  Future<void> markNotificationsRead() async {
    for (var i = 0; i < _notes.length; i++) {
      final n = _notes[i];
      if (n.readAt == null) {
        _notes[i] = AppNotification(
          id: n.id,
          kind: n.kind,
          title: n.title,
          body: n.body,
          createdAt: n.createdAt,
          readAt: DateTime.now(),
        );
      }
    }
  }

  @override
  Future<AccountRestriction?> myRestriction() async => null;

  // ------------------------------------------------------------- support ----

  String? _email;
  final _tickets = <SupportTicket>[];
  final _ticketsPerDay = <DateTime>[];

  static String newRef(String prefix, Random rand) {
    const alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
    return '$prefix-${List.generate(6, (_) => alphabet[rand.nextInt(alphabet.length)]).join()}';
  }

  @override
  Future<String?> supportEmail() async => _email ?? 'you@example.com';

  @override
  Future<SupportTicket> submitSupportTicket({
    required SupportCategory category,
    required String subject,
    required String description,
    Uint8List? screenshotWebp,
    TicketPriority priority = TicketPriority.normal,
    String? botConversationId,
  }) async {
    await _latency();
    final problem = validateTicket(subject: subject, description: description);
    if (problem != null) throw AppException(AppErrorCode.invalidInput, problem);
    final now = DateTime.now();
    _ticketsPerDay.removeWhere((t) => now.difference(t) > const Duration(days: 1));
    if (_ticketsPerDay.length >= 5) {
      throw const AppException(AppErrorCode.rateLimited, 'You’ve sent 5 requests today. Try again tomorrow.');
    }
    _ticketsPerDay.add(now);
    var no = newRef('VB', Random());
    while (_tickets.any((t) => t.ticketNo == no)) {
      no = newRef('VB', Random());
    }
    final t = SupportTicket(
      id: _uuid.v4(),
      ticketNo: no,
      category: category,
      subject: subject.trim(),
      description: description.trim(),
      status: TicketStatus.newTicket,
      createdAt: now,
      updatedAt: now,
      email: await supportEmail(),
      hasAttachment: false,
      userId: meId,
      priority: category == SupportCategory.safety && priority.index < TicketPriority.high.index ? TicketPriority.high : priority,
      botConversationId: botConversationId,
    );
    _tickets.insert(0, t);
    _persist();
    return t;
  }

  @override
  Future<List<SupportTicket>> myTickets() async => List.unmodifiable(_tickets);

  // ---- Help chatbot (demo: built from the bundled FAQ list; the live app reads admin-managed answers) ----
  BotConversation? _botLast;

  static SupportCategory _faqCat(SupportCategory c) => c;

  List<FaqEntry> get _allFaqs => [
    for (final cat in faqCategories)
      for (final (i, f) in cat.items.indexed)
        FaqEntry(id: '${cat.support.wire}-$i', category: _faqCat(cat.support), title: f.question, answer: f.answer),
  ];

  @override
  Future<BotConfig> supportBotConfig() async => BotConfig(
    enabled: true,
    welcome: 'Hi! Welcome to Vouby Support. How can we help you today?',
    fallback: 'Sorry, I didn’t quite get that. Could you rephrase it, or raise a support ticket and our team will help?',
    resolvedPrompt: 'Did that solve your issue?',
    ticketPrompt: 'I’m sorry that didn’t help. You can raise a support ticket and our team will look into it.',
    quickReplies: [for (final c in SupportCategoryX.helpTopics) c.label],
  );

  @override
  Future<List<FaqEntry>> supportFaqs({SupportCategory? category, String? query}) async {
    final q = (query ?? '').trim().toLowerCase();
    return [
      for (final f in _allFaqs)
        if ((category == null || f.category == category) &&
            (q.isEmpty || f.title.toLowerCase().contains(q) || f.answer.toLowerCase().contains(q)))
          f,
    ];
  }

  @override
  Future<BotAnswer?> supportBotAnswer(String text, {SupportCategory? category}) async {
    await _latency();
    final words = text.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 4).toSet();
    if (words.isEmpty) return null;
    final scored = [
      for (final f in _allFaqs)
        (
          f,
          words.where((w) => f.title.toLowerCase().contains(w)).length * 3 +
              words.where((w) => f.answer.toLowerCase().contains(w)).length,
        ),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    if (scored.first.$2 < 3) return null;
    return BotAnswer(
      entry: scored.first.$1,
      related: [
        for (final r in scored.skip(1).take(3))
          if (r.$2 > 0) (id: r.$1.id, title: r.$1.title),
      ],
    );
  }

  @override
  Future<String> saveBotConversation(String? sessionId, List<Map<String, dynamic>> messages) async {
    final id = sessionId ?? _uuid.v4();
    _botLast = BotConversation(id: id, messages: messages);
    return id;
  }

  @override
  Future<BotConversation?> lastBotConversation() async => _botLast;

  @override
  Future<void> reopenTicket(String ticketId) async {
    final i = _tickets.indexWhere((t) => t.id == ticketId);
    if (i < 0 || !_tickets[i].canReopen) {
      throw const AppException(AppErrorCode.invalidInput, 'This ticket can’t be reopened. Please raise a new one.');
    }
    _tickets[i] = _tickets[i].copyWith(status: TicketStatus.open, updatedAt: DateTime.now());
  }

  @override
  Future<void> rateTicket(String ticketId, int rating, {String? comment}) async {
    final i = _tickets.indexWhere((t) => t.id == ticketId);
    if (i < 0 || !_tickets[i].canRate) {
      throw const AppException(AppErrorCode.invalidInput, 'You can rate once the ticket is resolved.');
    }
    _tickets[i] = _tickets[i].copyWith(rating: rating);
  }

  @override
  Future<List<TicketEvent>> ticketEvents(String ticketId) async {
    final t = _tickets.where((x) => x.id == ticketId).firstOrNull;
    return t == null ? const [] : [TicketEvent(status: TicketStatus.newTicket, at: t.createdAt)];
  }

  /// Test only: the team moves a ticket to another status.
  /// Tests: a message arrives from [peerId] (unread until the chat is read).
  @visibleForTesting
  void receiveForTest(String peerId, String text) => _push(peerId, _msg(peerId, meId, content: text));

  @visibleForTesting
  void setTicketStatusForTest(String ticketId, TicketStatus status) {
    final i = _tickets.indexWhere((t) => t.id == ticketId);
    if (i >= 0) _tickets[i] = _tickets[i].copyWith(status: status, updatedAt: DateTime.now());
  }

  final _ticketMessages = <String, List<TicketMessage>>{};

  @override
  Future<List<TicketMessage>> ticketThread(String ticketId) async {
    final t = _tickets.firstWhere(
      (x) => x.id == ticketId,
      orElse: () => throw const AppException(AppErrorCode.unknown, 'Ticket not found'),
    );
    return [TicketMessage(id: 0, fromStaff: false, body: t.description, createdAt: t.createdAt), ...?_ticketMessages[ticketId]];
  }

  @override
  Future<void> replyToTicket(String ticketId, String body) async {
    if (body.trim().isEmpty) throw const AppException(AppErrorCode.invalidInput, 'Write a message first.');
    final list = _ticketMessages.putIfAbsent(ticketId, () => []);
    list.add(TicketMessage(id: list.length + 1, fromStaff: false, body: body.trim(), createdAt: DateTime.now()));
  }

  void setPremium(bool value) {
    premium = value;
    _persist();
    _social.add(null);
  }

  // ---------------------------------------------------------------- chat ----

  // Demo: the "server" is this object; due messages are released whenever the list is read or a chat is opened.
  final _scheduled = <ScheduledItem>[];

  @override
  Future<void> scheduleMessage(String peerId, String text, DateTime at) async {
    if (!_hasAccess) throw const AppException(AppErrorCode.subscriptionRequired, 'Messaging is part of Vouby Peek');
    if (!_connected(meId, peerId)) {
      throw const AppException(AppErrorCode.notConnected, 'Chat unlocks once the follow request is accepted.');
    }
    if (text.trim().isEmpty) throw const AppException(AppErrorCode.invalidInput, 'Write a message first.');
    if (!at.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      throw const AppException(AppErrorCode.invalidInput, 'Choose a time in the future.');
    }
    final id = _uuid.v4();
    _scheduled.add(
      ScheduledItem(id: id, peerId: peerId, clientId: id, sendAt: at, status: ScheduledStatus.scheduled, text: text.trim()),
    );
  }

  @override
  Future<void> cancelScheduled(String id) async {
    final i = _scheduled.indexWhere((x) => x.id == id && x.status == ScheduledStatus.scheduled);
    if (i < 0) return;
    final x = _scheduled[i];
    _scheduled[i] = ScheduledItem(
      id: x.id,
      peerId: x.peerId,
      clientId: x.clientId,
      sendAt: x.sendAt,
      status: ScheduledStatus.cancelled,
      text: x.text,
    );
  }

  @override
  Future<List<ScheduledItem>> scheduledMessages({String? peerId}) async {
    final now = DateTime.now();
    for (var i = 0; i < _scheduled.length; i++) {
      final x = _scheduled[i];
      if (x.status == ScheduledStatus.scheduled && !x.sendAt.isAfter(now)) {
        final m = _msg(meId, x.peerId, content: x.text);
        _push(x.peerId, m);
        _scheduled[i] = ScheduledItem(
          id: x.id,
          peerId: x.peerId,
          clientId: x.clientId,
          sendAt: x.sendAt,
          status: ScheduledStatus.sent,
          text: x.text,
          messageId: m.id,
          sentAt: now,
        );
      }
    }
    return [
      for (final x in _scheduled)
        if (peerId == null || x.peerId == peerId) x,
    ];
  }

  /// Test only: moves every waiting scheduled message's time back so it is due.
  @visibleForTesting
  Future<void> advanceClockForTest(Duration by) async {
    for (var i = 0; i < _scheduled.length; i++) {
      final x = _scheduled[i];
      _scheduled[i] = ScheduledItem(
        id: x.id,
        peerId: x.peerId,
        clientId: x.clientId,
        sendAt: x.sendAt.subtract(by),
        status: x.status,
        text: x.text,
        messageId: x.messageId,
        sentAt: x.sentAt,
      );
    }
  }

  final _disappearing = <String, Disappearing>{};

  @override
  Future<Disappearing> disappearing(String peerId) async => _disappearing[peerId] ?? Disappearing.off;

  @override
  Future<void> setDisappearing(String peerId, int seconds) async {
    if (seconds != 0 && !Disappearing.choices.contains(seconds)) {
      throw const AppException(AppErrorCode.invalidInput, 'Invalid duration');
    }
    _disappearing[peerId] = seconds == 0 ? Disappearing.off : Disappearing(seconds: seconds, setBy: meId, setAt: DateTime.now());
  }

  @override
  Future<void> purgeExpired(String peerId) async {
    final d = _disappearing[peerId];
    if (d == null || !d.on) return;
    final list = _threads[peerId];
    if (list == null) return;
    final now = DateTime.now();
    final before = list.length;
    list.removeWhere((m) => d.expired(m, now));
    if (list.length != before) _threadCtl[peerId]?.add(List.unmodifiable(list));
  }

  @override
  Stream<List<ChatMessage>> watchMessages(String peerId) {
    final ctl = _threadCtl.putIfAbsent(peerId, () => StreamController.broadcast());
    return Stream.multi((listener) {
      listener.add(List.unmodifiable(_threads[peerId] ?? const []));
      final sub = ctl.stream.listen(listener.add);
      listener.onCancel = sub.cancel;
    });
  }

  void _push(String peerId, ChatMessage m) {
    (_threads[peerId] ??= []).add(m);
    _threadCtl[peerId]?.add(List.unmodifiable(_threads[peerId]!));
    _social.add(null);
  }

  void _replace(String peerId, String id, ChatMessage Function(ChatMessage) f) {
    final t = _threads[peerId];
    if (t == null) return;
    for (var i = 0; i < t.length; i++) {
      if (t[i].id == id) t[i] = f(t[i]);
    }
    _threadCtl[peerId]?.add(List.unmodifiable(t));
    _social.add(null);
  }

  ChatMessage _mineOrThrow(String peerId, String id) {
    final m = (_threads[peerId] ?? const <ChatMessage>[])
        .where((x) => x.id == id && x.senderId == meId && !x.deleted)
        .firstOrNull;
    if (m == null) throw const AppException(AppErrorCode.invalidInput, 'That message can’t be changed.');
    return m;
  }

  @override
  Future<void> editMessage(String peerId, String messageId, String text) async {
    final t = text.trim();
    if (t.isEmpty) throw const AppException(AppErrorCode.invalidInput, 'Write something first.');
    final m = _mineOrThrow(peerId, messageId);
    if (m.content == null || m.isVoice || m.isImage) {
      throw const AppException(AppErrorCode.invalidInput, 'Only text messages can be edited.');
    }
    _replace(peerId, messageId, (x) => x.withEditedText(t));
  }

  @override
  Future<void> deleteMessage(String peerId, String messageId) async {
    final m = _mineOrThrow(peerId, messageId);
    if (!m.canDeleteForEveryone(meId, DateTime.now())) {
      throw const AppException(AppErrorCode.invalidInput, 'Messages can be deleted for everyone only within 7 days.');
    }
    _replace(peerId, messageId, (x) => x.asDeleted());
  }

  @override
  Future<void> deleteMessagesForMe(String peerId, List<String> messageIds) async {
    final t = _threads[peerId];
    if (t == null) return;
    final ids = messageIds.toSet();
    t.removeWhere((x) => ids.contains(x.id));
    _threadCtl[peerId]?.add(List.unmodifiable(t));
    _social.add(null);
  }

  @override
  Future<void> deleteMessagesForEveryone(String peerId, List<String> messageIds) async {
    final now = DateTime.now();
    for (final id in messageIds) {
      final m = _mineOrThrow(peerId, id);
      if (!m.canDeleteForEveryone(meId, now)) {
        throw const AppException(
          AppErrorCode.invalidInput,
          'Only your own messages sent in the last 7 days can be deleted for everyone.',
        );
      }
    }
    for (final id in messageIds) {
      _replace(peerId, id, (x) => x.asDeleted());
    }
  }

  @override
  Future<void> touchPresence() async {}

  @override
  Stream<PeerPresence?> watchPeerPresence(String peerId) async* {
    yield await peerPresence(peerId);
  }

  @override
  Future<FunLines> funLines() async => FunLines.defaults;

  int demoCallDays = 4;

  @override
  Future<int> callUnlockDays() async => demoCallDays;

  final startedCalls = <String>[];

  @override
  Future<void> startDemoCall(String peerId) async => startedCalls.add(peerId);

  // The demo uses the demo call screen (no audio service).
  @override
  bool get liveCalls => false;

  @override
  Future<String> callStart(String peerId) => throw UnimplementedError();

  @override
  Future<String> callRespond(String callId, bool accept) => throw UnimplementedError();

  @override
  Future<String> callEnd(String callId) => throw UnimplementedError();

  @override
  Future<VoiceCall?> callGet(String callId) => throw UnimplementedError();

  @override
  Future<VoiceCall?> callIncoming() async => null;

  @override
  Future<List<CallLog>> chatCalls(String peerId, {DateTime? before}) async {
    final all = [...?_calls[peerId]]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return all.where((c) => before == null || c.createdAt.isBefore(before)).take(50).toList();
  }

  @override
  Stream<void> callChanges() => _callCtl.stream;

  @override
  Future<void> markCallsSeen(String peerId) async {
    _callsSeen[peerId] = DateTime.now();
    _social.add(null);
  }

  /// Tests and the demo: a call with [peerId] just ended.
  void addCall(String peerId, CallLog call) {
    (_calls[peerId] ??= []).add(call);
    _callCtl.add(null);
    _social.add(null);
  }

  @override
  Future<CallCredentials> callCredentials(String callId) => throw UnimplementedError();

  @override
  Future<void> presenceOffline() async {}

  @override
  Future<PeerPresence?> peerPresence(String peerId) async {
    final t = await peerLastActive(peerId);
    return t == null ? null : PeerPresence(t, DateTime.now().difference(t).inSeconds < 120);
  }

  @override
  Future<DateTime?> peerLastActive(String peerId) async =>
      _connected(meId, peerId) ? DateTime.now().subtract(Duration(minutes: peerId.hashCode.abs() % 3 == 0 ? 0 : 47)) : null;

  @override
  Future<void> sendText(String peerId, String text, {ReplyRef? replyTo}) async {
    if (!_hasAccess) throw const AppException(AppErrorCode.subscriptionRequired, 'Messaging is part of Vouby Peek');
    if (!_connected(meId, peerId)) {
      throw const AppException(AppErrorCode.notConnected, 'Chat unlocks once the follow request is accepted.');
    }
    final m = _msg(meId, peerId, content: text);
    _push(
      peerId,
      replyTo == null
          ? m
          : ChatMessage(
              id: m.id,
              senderId: m.senderId,
              receiverId: m.receiverId,
              content: m.content,
              isRead: false,
              createdAt: m.createdAt,
              deliveredAt: m.deliveredAt,
              replyTo: replyTo,
            ),
    );
    _scheduleReply(peerId);
  }

  @override
  Future<void> sendVoice(String peerId, Uint8List aacBytes, {String? localPath, Duration duration = Duration.zero}) async {
    if (!_hasAccess) throw const AppException(AppErrorCode.subscriptionRequired, 'Messaging is part of Vouby Peek');
    if (!_connected(meId, peerId)) {
      throw const AppException(AppErrorCode.notConnected, 'Chat unlocks once the follow request is accepted.');
    }
    _push(peerId, _msg(meId, peerId, audio: localPath ?? ''));
    _scheduleReply(peerId, voiceReaction: true);
  }

  @override
  Future<void> sendImage(
    String peerId,
    Uint8List webp, {
    required int width,
    required int height,
    bool once = false,
    String? caption,
  }) async {
    if (!_hasAccess) throw const AppException(AppErrorCode.subscriptionRequired, 'Messaging is part of Vouby Peek');
    if (!_connected(meId, peerId)) {
      throw const AppException(AppErrorCode.notConnected, 'Chat unlocks once the follow request is accepted.');
    }
    if (webp.length > 400 * 1024) throw const AppException(AppErrorCode.invalidInput, 'That photo is too large.');
    _push(
      peerId,
      ChatMessage(
        id: _uuid.v4(),
        senderId: meId,
        receiverId: peerId,
        content: caption,
        localImageUrl: MemoryImages.put(webp),
        isRead: false,
        createdAt: DateTime.now(),
        deliveredAt: DateTime.now(),
        viewOnce: once,
      ),
    );
    _scheduleReply(peerId);
  }

  @override
  Uint8List? cachedImageBytes(ChatMessage message) {
    final url = message.localImageUrl;
    return url == null ? null : MemoryImages.get(url);
  }

  @override
  Future<Uint8List> imageBytes(ChatMessage message) async {
    final url = message.localImageUrl;
    final bytes = url == null ? null : MemoryImages.get(url);
    if (bytes == null) throw const AppException(AppErrorCode.unknown, 'Photo not available');
    return bytes;
  }

  @override
  Future<void> markListened(String messageId) async {}

  @override
  Future<void> markPhotoViewed(String peerId, String messageId) async {
    final t = _threads[peerId];
    if (t == null) return;
    final i = t.indexWhere((m) => m.id == messageId);
    if (i < 0) return;
    t[i] = t[i].asViewed();
    _threadCtl[peerId]?.add(List.unmodifiable(t));
  }

  @override
  Future<void> markThreadRead(String peerId) async {
    final t = _threads[peerId];
    if (t == null) return;
    var changed = false;
    for (var i = 0; i < t.length; i++) {
      final m = t[i];
      if (m.receiverId == meId && !m.isRead) {
        t[i] = m.copyWith(isRead: true);
        changed = true;
      }
    }
    if (changed) {
      _threadCtl[peerId]?.add(List.unmodifiable(t));
      _social.add(null);
    }
  }

  @override
  bool get isEndToEndEncrypted => false;

  @override
  Future<VoicePlayback> voicePlayback(ChatMessage message) async => VoicePlayback.url(message.localAudioPath ?? '');

  @override
  Future<String?> safetyNumber(String peerId) async => null;

  void _endConnection(String peerId) {
    for (final key in [(meId, peerId), (peerId, meId)]) {
      final row = _swipes[key];
      if (row != null && row.action == 'accepted') row.action = 'rejected';
    }
    _threads.remove(peerId);
    _social.add(null);
  }

  @override
  Future<void> unmatch(String peerId) async => _endConnection(peerId);

  @override
  Future<void> blockUser(String peerId) async {
    final who = _people[peerId]?.profile;
    if (who != null) {
      _blocked[peerId] = BlockedUser(id: peerId, fullName: who.fullName, city: who.city, blockedAt: DateTime.now());
    }
    _endConnection(peerId);
    _swipes.remove((peerId, meId));
    _swipes[(meId, peerId)] = _Swipe(meId, peerId, 'rejected');
    _social.add(null);
  }

  final _blocked = <String, BlockedUser>{};

  @override
  Future<List<BlockedUser>> blockedUsers() async => _blocked.values.toList()..sort((a, b) => b.blockedAt.compareTo(a.blockedAt));

  @override
  Future<void> unblock(String peerId) async {
    _blocked.remove(peerId);
    _social.add(null);
  }

  @override
  Future<void> report(
    String peerId,
    ReportReason reason, {
    String? details,
    List<ChatMessage> evidence = const [],
    bool block = true,
  }) async {
    await _latency();
    // Same rule as the server: "Appears under 18" hides the profile from
    // discovery until a moderator reviews it.
    if (reason == ReportReason.underage) _hiddenPendingReview.add(peerId);
    if (block) await blockUser(peerId);
  }

  final _hiddenPendingReview = <String>{};

  final _reports = <StaffReport>[];

  @override
  Future<String> reportWithEvidence(
    String peerId,
    ReportReason reason, {
    String? details,
    String? contentRef,
    ReportEvidence evidence = const ReportEvidence(),
    bool block = true,
  }) async {
    await _latency();
    final no = newRef('R', Random());
    _reports.add(
      StaffReport(
        id: _uuid.v4(),
        reportNo: no,
        reporterId: meId,
        reportedId: peerId,
        reason: reason,
        details: details,
        contentRef: contentRef,
        hasEvidence: evidence.texts.isNotEmpty,
        evidenceFiles: evidence.images.length,
        createdAt: DateTime.now(),
        status: 'open',
      ),
    );
    if (reason == ReportReason.underage) _hiddenPendingReview.add(peerId);
    if (block) await blockUser(peerId);
    return no;
  }

  // ------------------------------------------------------ consent & age ----

  String? _consentVersion;
  DateTime? _dob;

  static int _ageFrom(DateTime dob) {
    final now = DateTime.now();
    var age = now.year - dob.year;
    if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) age--;
    return age;
  }

  @override
  Future<String?> acceptedPolicyVersion() async => _consentVersion;

  @override
  Future<void> recordConsent(String version) async {
    _consentVersion = version;
    _persist();
  }

  @override
  Future<bool> hasDob() async => _dob != null;

  @override
  Future<int> setDob(DateTime dob) async {
    await _latency();
    if (_dob != null) throw const AppException(AppErrorCode.dobLocked, 'Your date of birth can’t be changed.');
    final age = _ageFrom(dob);
    if (dob.isAfter(DateTime.now()) || age > 100) throw const AppException(AppErrorCode.unknown, 'Enter a valid date of birth.');
    if (age < AppConfig.minimumAge) {
      throw const AppException(AppErrorCode.underage, 'Vouby is only for people aged 18 and over.');
    }
    _dob = dob;
    _persist();
    return age;
  }

  // -------------------------------------------------------- verification ----

  var _verification = VerificationStatus.none;
  static const _poses = [
    'Touch your nose with your right index finger',
    'Give a thumbs up with your left hand',
    'Make a peace sign next to your right cheek',
    'Cover your left eye with your left hand',
  ];

  @override
  Future<VerificationStatus> verificationStatus() async => _verification;

  @override
  Future<VerificationStart> startVerification() async {
    await _latency();
    if (_verification == VerificationStatus.pending) {
      throw const AppException(AppErrorCode.verificationPending, 'Your verification is being reviewed.');
    }
    return VerificationStart(requestId: _uuid.v4(), pose: _poses[_rand.nextInt(_poses.length)]);
  }

  @override
  Future<VerificationNotice?> verificationNotice() async => null;

  @override
  Future<void> syncMedia() async {}

  @override
  Future<void> submitVerificationSelfie(String requestId, Uint8List jpeg) async {
    await _latency();
    _verification = VerificationStatus.pending;
    // Demo has no staff: approve after a short delay so the badge can be seen.
    Timer(const Duration(seconds: 5), () {
      _verification = VerificationStatus.approved;
      _me = _me?.copyWith(isVerified: true);
      _persist();
      _social.add(null);
    });
  }

  final _demoSessionStart = DateTime.now();

  @override
  Future<List<SessionInfo>> sessions() async => [
    SessionInfo(
      id: 's1',
      createdAt: _demoSessionStart,
      lastActive: DateTime.now(),
      userAgent: 'This device',
      isCurrent: true,
      aal: _mfaVerified ? 'aal2' : 'aal1',
    ),
  ];

  @override
  Future<void> revokeSession(String sessionId) async {}

  @override
  Future<void> signOutOtherSessions() async {}

  /// Sample messages for the preview build (nothing is sent anywhere).
  final List<VoubyBroadcastRow> demoBroadcasts = [];

  @override
  Future<List<VoubyBroadcastRow>> voubyBroadcasts({DateTime? since}) async => [
    for (final b in demoBroadcasts)
      if (since == null || b.deliveredAt.isAfter(since)) b,
  ];

  @override
  Future<void> markVoubyBroadcast(String id, {required bool click}) async {}

  @override
  Future<String?> voubyBroadcastImageUrl(String path) async => null;

  @override
  Future<List<DeviceInfo>> devices() async => [
    DeviceInfo(
      id: 'd1',
      label: 'Android phone',
      platform: 'android',
      createdAt: _demoSessionStart,
      lastSeen: DateTime.now(),
      isThisDevice: true,
    ),
  ];

  @override
  Future<void> revokeDevice(String deviceId) async {}

  bool _mfaVerified = false;
  String? _mfaFactor;

  @override
  Future<MfaState> mfaState() async => MfaState(
    verifiedFactorIds: [if (_mfaVerified && _mfaFactor != null) _mfaFactor!],
    sessionIsAal2: _mfaVerified,
    needsChallenge: false,
  );

  @override
  Future<TotpEnrollment> enrollTotp() async {
    _mfaFactor = 'demo-factor';
    return const TotpEnrollment(
      factorId: 'demo-factor',
      secret: 'DEMODEMODEMODEMO',
      uri: 'otpauth://totp/Vouby:demo?secret=DEMODEMODEMODEMO&issuer=Vouby',
    );
  }

  @override
  Future<void> verifyTotp(String factorId, String code) async {
    await _latency();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw const AppException(AppErrorCode.mfaRequired, 'Enter the 6-digit code (any digits work in demo).');
    }
    _mfaVerified = true;
  }

  @override
  Future<void> removeTotp(String factorId) async {
    _mfaVerified = false;
    _mfaFactor = null;
  }

  @override
  Future<void> deleteAccount({String? reason, String? details}) async {
    await _latency();
    deletionReasons.add((reason ?? 'no_answer', details));
    _me = null;
    await signOut();
  }

  /// Tests: the reasons given by accounts deleted in this demo (anonymous, like on the server).
  final deletionReasons = <(String, String?)>[];

  /// People whose account was deleted while the chat with them stays.
  final _deletedPeers = <String>{};

  /// Tests and the demo: [peerId] deleted their account. The connection ends, the chat history stays.
  /// Test/demo helper: the other person sends a photo.
  @visibleForTesting
  void simulatePeerPhoto(String peerId, Uint8List webp) {
    _push(
      peerId,
      ChatMessage(
        id: _uuid.v4(),
        senderId: peerId,
        receiverId: meId,
        content: null,
        localImageUrl: MemoryImages.put(webp),
        isRead: false,
        createdAt: DateTime.now(),
        deliveredAt: DateTime.now(),
      ),
    );
  }

  void simulatePeerDeleted(String peerId) {
    _swipes.removeWhere((k, v) => (k.$1 == peerId && k.$2 == meId) || (k.$2 == peerId && k.$1 == meId));
    _deletedPeers.add(peerId);
    _social.add(null);
  }

  @override
  Future<void> deleteChat(String peerId) async {
    _threads.remove(peerId);
    _calls.remove(peerId);
    _deletedPeers.remove(peerId);
    _social.add(null);
  }

  @override
  Future<void> removeDeletedChat(String peerId) async {
    _deletedPeers.remove(peerId);
    _threads.remove(peerId);
    _social.add(null);
  }

  /// Demo builds made with --dart-define=DEMO_STAFF=true show the staff
  /// dashboard with the demo's own reports and tickets.
  static const staffPreview = bool.fromEnvironment('DEMO_STAFF');

  // ------------------------------------------------------------- helpers ----

  bool _connected(String a, String b) => _swipes[(a, b)]?.action == 'accepted' || _swipes[(b, a)]?.action == 'accepted';

  ChatMessage _msg(String from, String to, {String? content, String? audio, DateTime? at}) => ChatMessage(
    id: _uuid.v4(),
    senderId: from,
    receiverId: to,
    content: content,
    localAudioPath: audio,
    isRead: false,
    createdAt: at ?? DateTime.now(),
    // The demo's other people are always online: delivered at once.
    deliveredAt: DateTime.now(),
  );

  static const _openers = ['Hey! Thanks for the follow 😊', 'Hii, nice to connect here!', 'Heyy, your profile made me smile 🙂'];
  static const _replies = [
    'Haha that’s so true 😄',
    'Same here! Have you been to the new café near Marine Drive?',
    'Ooh tell me more',
    'I’m free this weekend actually',
    'That sounds fun!',
    'Wait, really? 😂',
    'What kind of music are you into?',
  ];

  void _scheduleReply(String peerId, {Duration? delay, bool opener = false, bool voiceReaction = false}) {
    Timer(delay ?? Duration(milliseconds: 1600 + _rand.nextInt(1800)), () {
      if (!_connected(meId, peerId)) return;
      final text = opener
          ? _openers[_rand.nextInt(_openers.length)]
          : voiceReaction
          ? 'Aww I love your voice 🙈'
          : _replies[_rand.nextInt(_replies.length)];
      _push(peerId, _msg(peerId, meId, content: text));
    });
  }

  Future<void> _latency() => Future.delayed(Duration(milliseconds: 250 + _rand.nextInt(250)));

  void _seed() {
    final seeds = <_Seed>[
      _Seed(
        'Ananya Menon',
        24,
        'Kochi',
        'Filter coffee, Fort Kochi sunsets and too many plants 🌿',
        ['Photography', 'Kathakali', 'Cafés', 'Indie music'],
        premium: true,
        accepts: true,
      ),
      _Seed('Arjun Nair', 27, 'Kochi', 'Product designer. Weekend trekker. Will judge your biryani spot.', [
        'Trekking',
        'Design',
        'Football',
        'Biryani',
      ], accepts: true),
      _Seed(
        'Meera Pillai',
        23,
        'Thiruvananthapuram',
        'Med student who still finds time for Carnatic music 🎶',
        ['Music', 'Reading', 'Beaches'],
        accepts: false,
        verified: false,
      ),
      _Seed('Rahul Krishnan', 26, 'Kozhikode', 'Halwa connoisseur. Beach runs at 6am. Ask me about F1.', [
        'Running',
        'F1',
        'Food',
      ], accepts: true),
      _Seed(
        'Diya Thomas',
        25,
        'Kochi',
        'Marketing by day, salsa by night 💃',
        ['Dance', 'Travel', 'Brunch'],
        premium: true,
        accepts: true,
      ),
      _Seed(
        'Nikhil Varma',
        28,
        'Thrissur',
        'Pooram every year. Engineer, amateur chef, dog dad 🐕',
        ['Cooking', 'Dogs', 'Festivals'],
        accepts: false,
        verified: false,
      ),
      _Seed('Sneha Joseph', 22, 'Kottayam', 'Literature grad. Rain + books + chai = perfect day.', [
        'Books',
        'Poetry',
        'Chai',
      ], accepts: true),
      _Seed('Aditya Shenoy', 29, 'Kochi', 'Startup founder. Ocean kayaker. Terrible at small talk, great at deep talk.', [
        'Kayaking',
        'Startups',
        'Podcasts',
      ], accepts: true),
      _Seed('Fathima Rasheed', 24, 'Kozhikode', 'Architecture student 🏛️ Sketching old Calicut streets.', [
        'Sketching',
        'Heritage',
        'Film',
      ], accepts: true),
      _Seed(
        'Vishnu Prasad',
        25,
        'Thiruvananthapuram',
        'Cricket, coding and coconut everything.',
        ['Cricket', 'Gaming', 'Coding'],
        accepts: false,
        verified: false,
      ),
      _Seed('Lakshmi Iyer', 26, 'Palakkad', 'Bharatanatyam dancer & UX writer. Looking for good conversations.', [
        'Dance',
        'Writing',
        'Yoga',
      ], accepts: true),
      _Seed('Kiran George', 27, 'Alappuzha', 'Houseboat sunsets & backwater cycling 🚲', [
        'Cycling',
        'Photography',
        'Nature',
      ], accepts: true),
    ];
    for (final s in seeds) {
      _people[s.profile.id] = s;
    }

    final now = DateTime.now();
    // Incoming follow requests (the "Who Requested You" tab).
    _swipes[(
      seeds[4].profile.id,
      meId,
    )] = _Swipe(seeds[4].profile.id, meId, 'follow_requested', now.subtract(const Duration(hours: 2)))
      ..introPromptId = 'p1'
      ..introText = 'Okay but which café? I need names.';
    _swipes[(seeds[6].profile.id, meId)] = _Swipe(
      seeds[6].profile.id,
      meId,
      'follow_requested',
      now.subtract(const Duration(hours: 5)),
    );
    _swipes[(seeds[9].profile.id, meId)] = _Swipe(
      seeds[9].profile.id,
      meId,
      'follow_requested',
      now.subtract(const Duration(days: 1)),
    );

    // One existing mutual connection with history so chat is explorable immediately.
    final a = seeds[0].profile.id;
    _swipes[(meId, a)] = _Swipe(meId, a, 'accepted', now.subtract(const Duration(days: 1)))
      ..respondedAt = now.subtract(const Duration(hours: 20));
    _threads[a] = [
      _msg(a, meId, content: 'Hey! Thanks for the follow 😊', at: now.subtract(const Duration(hours: 19))),
      _msg(meId, a, content: 'Hi Ananya! Loved your sunset pics', at: now.subtract(const Duration(hours: 18))),
      _msg(a, meId, content: 'Haha thank you! Have you tried Kashi Art Café?', at: now.subtract(const Duration(minutes: 30))),
    ];
    // Sample calls covering every way a call can end. They happened before this session, so they are already "seen".
    var n = 0;
    CallLog call(bool outgoing, String state, Duration ago, {int? talkSeconds}) {
      final at = now.subtract(ago);
      return CallLog(
        id: 'demo-call-${n++}',
        outgoing: outgoing,
        state: state,
        createdAt: at,
        answeredAt: talkSeconds == null ? null : at.add(const Duration(seconds: 6)),
        endedAt: talkSeconds == null ? at.add(const Duration(seconds: 40)) : at.add(Duration(seconds: 6 + talkSeconds)),
      );
    }

    _calls[a] = [
      call(true, 'ended', const Duration(hours: 18, minutes: 30), talkSeconds: 272), // answered 4:32
      call(false, 'ended', const Duration(hours: 17, minutes: 40), talkSeconds: 527), // answered 8:47
      call(true, 'missed', const Duration(hours: 16), talkSeconds: null), // no answer
      call(false, 'missed', const Duration(hours: 14)), // missed
      call(true, 'declined', const Duration(hours: 12)),
      call(false, 'declined', const Duration(hours: 10)),
      call(true, 'cancelled', const Duration(hours: 8)),
      call(true, 'ended', const Duration(hours: 5), talkSeconds: 3735), // answered 1:02:15
    ];
    _callsSeen[a] = now;
  }
}

class _Seed {
  _Seed(
    String name,
    int age,
    String city,
    String bio,
    List<String> interests, {
    bool premium = false,
    required bool accepts,
    bool verified = true,
  }) : acceptsFollows = accepts,
       profile = _build(name, age, city, bio, interests, premium, verified);

  static PublicProfile _build(
    String name,
    int age,
    String city,
    String bio,
    List<String> interests,
    bool premium,
    bool verified,
  ) {
    final first = name.split(' ').first;
    final key = first.toLowerCase();
    final x = _demoDetails[key] ?? const _Details();
    final photos = [
      'asset:assets/demo/p_$key.jpg',
      for (var i = 0; i < 5; i++) 'asset:assets/demo/g_${(name.length * 3 + i * 5) % 12}.jpg',
    ];
    return PublicProfile(
      id: 'u_$key',
      fullName: name,
      age: age,
      city: city,
      bio: bio,
      primaryPhoto: photos.first,
      isPremium: premium,
      isVerified: verified,
      photoCount: photos.length,
      photos: photos,
      interestTags: [...interests, ...x.moreTags],
      occupation: x.occupation,
      education: x.education,
      heightCm: x.height,
      gender: x.gender,
      pronouns: x.pronouns,
      languages: x.languages,
      lifestyle: x.lifestyle,
      prompts: [
        for (final (id, answer) in x.prompts) ProfilePrompt(promptId: id, question: promptById(id)!.question, answer: answer),
      ],
      topArtists: [
        for (final a in DemoBackend._demoArtists)
          if (x.artists.contains(a.name)) a,
      ],
      topTracks: DemoBackend.demoTopTracks(x.artists),
      recentTracks: x.artists.isEmpty ? const [] : DemoBackend.demoRecent(DateTime.now()).take(3).toList(),
      musicLinked: x.artists.isNotEmpty,
      isOnboarded: true,
    );
  }

  final PublicProfile profile;
  final bool acceptsFollows;
}

class _Details {
  const _Details({
    this.occupation,
    this.education,
    this.height,
    this.gender,
    this.pronouns,
    this.lifestyle = const {},
    this.prompts = const [],
    this.artists = const [],
    this.moreTags = const [],
  });
  final String? occupation;
  final String? education;
  final int? height;
  final String? gender;
  final String? pronouns;
  final List<String> languages = const ['Malayalam', 'English'];
  final Map<String, String> lifestyle;
  final List<(String, String)> prompts;
  final List<String> artists;
  final List<String> moreTags;
}

const _demoDetails = <String, _Details>{
  'ananya': _Details(
    occupation: 'Photographer',
    education: 'St. Teresa’s College',
    height: 162,
    gender: 'woman',
    pronouns: 'she/her',
    lifestyle: {'intention': 'long_term', 'activity': 'sometimes', 'drinking': 'socially', 'zodiac': 'libra'},
    prompts: [
      ('p1', 'The 6 pm light on the Fort Kochi ferry. I’ve photographed it a hundred times.'),
      ('p6', 'Cafés in Mattancherry that still let you sit for three hours.'),
    ],
    artists: ['When Chai Met Toast', 'Prateek Kuhad', 'Sushin Shyam'],
    moreTags: ['Filter coffee'],
  ),
  'arjun': _Details(
    occupation: 'Product designer',
    education: 'NID Ahmedabad',
    height: 178,
    gender: 'man',
    pronouns: 'he/him',
    lifestyle: {'intention': 'long_term_open', 'activity': 'often', 'drinking': 'socially', 'smoking': 'never'},
    prompts: [
      ('p2', 'Kozhikode biryani beats Thalassery biryani. Fight me, politely.'),
      ('p8', 'Finishing a trek before the group that left an hour earlier.'),
    ],
    artists: ['Thaikkudam Bridge', 'A. R. Rahman', 'Hanumankind'],
  ),
  'meera': _Details(
    occupation: 'Medical student',
    education: 'Government Medical College',
    height: 158,
    gender: 'woman',
    lifestyle: {'intention': 'figuring_out', 'drinking': 'never', 'smoking': 'never', 'zodiac': 'virgo'},
    prompts: [('p9', 'Veena. Grade 3 and my neighbours are very patient.'), ('p13', 'You ask a follow-up question.')],
    artists: ['Shreya Ghoshal', 'A. R. Rahman'],
  ),
  'rahul': _Details(
    occupation: 'Data analyst',
    education: 'NIT Calicut',
    height: 175,
    gender: 'man',
    lifestyle: {'intention': 'long_term', 'activity': 'daily', 'drinking': 'sober'},
    prompts: [
      ('p10', 'Formula 1 tyre strategy. Ask me why Monaco is a parade.'),
      ('p4', 'Beach run at 6, halwa on Mittai Theruvu at 11, nap till 4.'),
    ],
    artists: ['Anirudh Ravichander', 'Hanumankind'],
  ),
  'diya': _Details(
    occupation: 'Marketing lead',
    education: 'MBA, Kochi',
    height: 163,
    gender: 'woman',
    pronouns: 'she/her',
    lifestyle: {'intention': 'long_term', 'activity': 'often', 'drinking': 'socially', 'zodiac': 'leo', 'culture': 'malayali'},
    prompts: [
      ('p4', 'Fort Kochi at sunrise, appam for breakfast, then a nap I won’t apologise for.'),
      ('p11', 'You text back with full sentences and actually make the plan.'),
      ('p16', 'I’ve danced on a stage in Lisbon. I can whistle with two fingers. I like early mornings.'),
    ],
    artists: ['Sushin Shyam', 'Prateek Kuhad', 'When Chai Met Toast', 'A. R. Rahman'],
  ),
  'nikhil': _Details(
    occupation: 'Civil engineer',
    education: 'GEC Thrissur',
    height: 180,
    gender: 'man',
    lifestyle: {'intention': 'long_term', 'drinking': 'socially'},
    prompts: [
      ('p15', 'The year I tried to cook sadya for 30 people. There was a fire. A small one.'),
      ('p12', 'Bring your dog. Mine will do the rest.'),
    ],
    artists: ['Thaikkudam Bridge'],
  ),
  'sneha': _Details(
    occupation: 'Copy editor',
    education: 'CMS College Kottayam',
    height: 160,
    gender: 'woman',
    pronouns: 'she/her',
    lifestyle: {'intention': 'long_term', 'activity': 'rarely', 'drinking': 'never', 'zodiac': 'pisces'},
    prompts: [
      ('p6', 'Malayalam novels that should be translated. I have a list of eleven.'),
      ('p1', 'Rain on the tin roof at my grandmother’s place, plus chai.'),
    ],
    artists: ['Prateek Kuhad', 'Shreya Ghoshal'],
  ),
  'aditya': _Details(
    occupation: 'Founder',
    education: 'IIT Madras',
    height: 183,
    gender: 'man',
    lifestyle: {'intention': 'long_term_open', 'activity': 'daily', 'drinking': 'socially'},
    prompts: [
      ('p14', 'Small talk is a skill, not a waste of time. I’m bad at it anyway.'),
      ('p5', 'Kayaking the Kumbalangi backwaters at full moon.'),
    ],
    artists: ['Hanumankind', 'Sushin Shyam'],
  ),
  'fathima': _Details(
    occupation: 'Architecture student',
    education: 'NIT Calicut',
    height: 157,
    gender: 'woman',
    lifestyle: {'intention': 'figuring_out', 'drinking': 'never', 'smoking': 'never'},
    prompts: [
      ('p10', 'Calicut’s old warehouse roofs. The tiles have stamps from 1880s factories.'),
      ('p3', 'Finding a 1930s building plan at a raddi shop last Tuesday.'),
    ],
    artists: ['A. R. Rahman', 'When Chai Met Toast'],
  ),
  'vishnu': _Details(
    occupation: 'Software engineer',
    education: 'CET Trivandrum',
    height: 172,
    gender: 'man',
    lifestyle: {'activity': 'sometimes', 'drinking': 'socially'},
    prompts: [('p8', 'Gully cricket. I keep score in a notebook.'), ('p2', 'Pineapple belongs in pulissery and on pizza.')],
    artists: ['Anirudh Ravichander'],
  ),
  'lakshmi': _Details(
    occupation: 'UX writer',
    education: 'Kalakshetra',
    height: 165,
    gender: 'woman',
    pronouns: 'she/her',
    lifestyle: {'intention': 'long_term', 'activity': 'daily', 'drinking': 'never', 'zodiac': 'cancer'},
    prompts: [('p7', '“Will turn your grocery list into a poem.” – my roommate'), ('p13', 'You’re kind to auto drivers.')],
    artists: ['Shreya Ghoshal', 'Prateek Kuhad'],
  ),
  'kiran': _Details(
    occupation: 'Travel guide',
    education: 'SD College Alappuzha',
    height: 176,
    gender: 'man',
    lifestyle: {'intention': 'short_term_open', 'activity': 'daily'},
    prompts: [('p5', 'Cycling the full Vembanad loop in one day.'), ('p6', 'Houseboats that don’t blast music.')],
    artists: ['Thaikkudam Bridge', 'When Chai Met Toast'],
  ),
};

class _Swipe {
  _Swipe(this.sender, this.receiver, this.action, [DateTime? at]) : id = const Uuid().v4(), createdAt = at ?? DateTime.now();

  final String id;
  final String sender;
  final String receiver;
  String action;
  final DateTime createdAt;
  DateTime? respondedAt;
  String? introPromptId;
  String? introText;
}
