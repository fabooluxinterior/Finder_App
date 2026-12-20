import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide OtpChannel;
import 'package:uuid/uuid.dart';

import '../core/verdict_store.dart';
import '../core/config.dart';
import '../core/app_info.dart';
import '../core/errors.dart';
import '../core/media_auth.dart';
import '../core/media_cache.dart';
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
import '../security/e2ee_engine.dart';
import '../security/message_vault.dart';
import '../security/secure_kv.dart';
import 'backend.dart';

import 'package:finder_app/integrations/spotify_future/spotify_direct.dart';
import 'package:finder_app/integrations/spotify_future/spotify_future.dart';

import 'supabase_key_directory.dart';

class SupabaseBackend implements FinderBackend {
  SupabaseBackend(this._db, {required SecureKv kv, SpotifyDirect? spotify})
    : _kv = kv,
      _spotify =
          spotify ?? (spotifyEnabled && SpotifyDirect.configured ? SpotifyDirect(clientId: SpotifyDirect.envClientId) : null),
      _vault = MessageVault(kv),
      _engine = E2eeEngine(
        directory: SupabaseKeyDirectory(_db),
        kv: kv,
        platform: kIsWeb ? 'web' : (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'),
        label: kIsWeb ? 'Web browser' : (defaultTargetPlatform == TargetPlatform.iOS ? 'iPhone' : 'Android phone'),
      ) {
    MediaAuth.baseUrl = '${AppConfig.supabaseUrl}/functions/v1/media/';
    MediaAuth.scope = () => _db.auth.currentUser?.id;
    MediaAuth.headers = () => {
      'Authorization': 'Bearer ${_db.auth.currentSession?.accessToken ?? ''}',
      'apikey': AppConfig.supabaseAnonKey,
    };
  }

  final SupabaseClient _db;
  final SecureKv _kv;
  final SpotifyDirect? _spotify;
  final MessageVault _vault;
  final E2eeEngine _engine;
  static const _uuid = Uuid();

  String get _me {
    final id = _db.auth.currentUser?.id;
    if (id == null) throw const AppException(AppErrorCode.unknown, 'Not signed in');
    return id;
  }

  @override
  String? get currentUserId => _db.auth.currentUser?.id;

  @override
  bool get isEndToEndEncrypted => true;

  @override
  Stream<String?> authChanges() async* {
    _startOutboxTimer();
    yield currentUserId;
    // A failed token refresh (no internet) is reported as an error on this stream; it must never turn the screen into an error page.
    yield* _db.auth.onAuthStateChange.map((s) => s.session?.user.id).distinct().handleError((_) {});
  }

  static String _mediaUrl(String id) => '${AppConfig.supabaseUrl}/functions/v1/media/$id';

  // ---------------------------------------------------------------- auth ----

  @override
  Future<void> sendOtp(OtpChannel channel, String target) => _guard(() async {
    if (channel == OtpChannel.email) {
      // Email sign-in is kept for accounts that already use it; new
      // accounts sign up with their mobile number and add an email after.
      await _db.auth.signInWithOtp(email: target, shouldCreateUser: false);
    } else {
      await _db.auth.signInWithOtp(phone: target, shouldCreateUser: true);
    }
  });

  @override
  Future<void> verifyOtp(OtpChannel channel, String target, String code) => _guard(() async {
    if (channel == OtpChannel.email) {
      await _db.auth.verifyOTP(email: target, token: code, type: OtpType.email);
    } else {
      await _db.auth.verifyOTP(phone: target, token: code, type: OtpType.sms);
    }
  });

  @override
  Future<String?> contactEmail() => _guard(() async {
    final v = await _db.rpc('my_contact_email');
    final t = (v as String?)?.trim();
    return (t == null || t.isEmpty) ? null : t;
  });

  @override
  Future<void> setContactEmail(String email) => _guard(() async {
    await _db.rpc('set_contact_email', params: {'p_email': email});
  });

  /// Sign out: ends the server session only. Chats, encryption keys and cached photos STAY on this phone (they are
  /// stored per account, encrypted with a key in the phone's secure hardware), so signing in again shows every chat.
  /// They are erased only when the account is deleted ([deleteAccount]) or the app's data is cleared by the person.
  @override
  Future<void> signOut() async {
    await _stopInbox();
    try {
      final base = await getApplicationCacheDirectory();
      final dir = Directory('${base.path}/vouby_chat');
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
    _imageCache.clear();
    _voiceCache.clear();
    await VerdictStore.clear();
    await _db.auth.signOut();
    _readyFor = null;
  }

  // --------------------------------------------------------------- crypto ----

  String? _readyFor;
  Future<void>? _readying;

  /// Creates/loads this device's E2EE identity and starts the inbox.
  Future<void> _ready() {
    final me = _me;
    if (_readyFor == me) return Future.value();
    return _readying ??= () async {
      try {
        await _engine.ensureReady(me);
        _readyFor = me;
        await _startInbox();
      } finally {
        _readying = null;
      }
    }();
  }

  RealtimeChannel? _inbox;
  final _threads = <String, StreamController<List<ChatMessage>>>{};
  final _social = StreamController<void>.broadcast();
  Future<void> _draining = Future.value();

  Future<void> _startInbox() async {
    await _stopInbox();
    final me = _me;
    _inbox = _db.channel('inbox:${_engine.deviceId}')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'message_envelopes',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'recipient_device_id', value: _engine.deviceId),
        callback: (_) => _drain(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'messages',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'sender_id', value: me),
        callback: (p) => _onReadReceipt(p.newRecord),
      )
      ..subscribe();
    unawaited(_drain());
  }

  Future<void> _stopInbox() async {
    if (_inbox != null) await _db.removeChannel(_inbox!);
    _inbox = null;
  }

  /// Fetches, decrypts, stores and acknowledges envelopes for this device.
  Future<void> _drain() => _draining = _draining
      .then((_) async {
        final me = _me;
        final rows = await _db
            .from('message_envelopes')
            .select(
              'message_id, message_type, ciphertext, messages!inner(id, sender_id, receiver_id, sender_device_id, created_at, is_read)',
            )
            .eq('recipient_device_id', _engine.deviceId)
            .order('created_at')
            .limit(100);
        if (rows.isEmpty) return;
        final acked = <String>[];
        final delivered = <String>[];
        final touched = <String>{};
        for (final r in rows) {
          final m = r['messages'] as Map<String, dynamic>;
          final sender = m['sender_id'] as String;
          final peer = sender == me ? m['receiver_id'] as String : sender;
          final createdAt = DateTime.parse(m['created_at'] as String).toLocal();
          ChatMessage msg;
          try {
            final plain = await _engine.decrypt(
              senderDeviceId: m['sender_device_id'] as String,
              type: (r['message_type'] as num).toInt(),
              ciphertext: r['ciphertext'] as String,
            );
            final p = SecurePayload.decode(plain);
            if (!await _vault.markSeen(me, sender, p.clientId)) {
              acked.add(r['message_id'] as String);
              // Already stored earlier (e.g. the app was closed before it could tell the sender): say "delivered" again.
              if (sender != me) delivered.add(r['message_id'] as String);
              continue; // duplicate / replayed payload
            }
            if (p.isControl) {
              // An edit or a delete of an earlier message: only its own sender may change it.
              final list = await _applyControl(me, peer, sender, p);
              _threads[peer]?.add(list);
              touched.add(peer);
              acked.add(r['message_id'] as String);
              continue;
            }
            msg = ChatMessage(
              id: m['id'] as String,
              senderId: sender,
              receiverId: m['receiver_id'] as String,
              content: p.text,
              voice: p.voice,
              image: p.image,
              isRead: m['is_read'] as bool? ?? false,
              createdAt: createdAt,
              replyTo: p.reply,
              viewOnce: p.image?.once ?? false,
            );
          } catch (_) {
            msg = ChatMessage(
              id: m['id'] as String,
              senderId: sender,
              receiverId: m['receiver_id'] as String,
              content: '⚠️ This message couldn’t be decrypted on this device.',
              isRead: true,
              createdAt: createdAt,
            );
          }
          final list = await _vault.upsert(me, peer, msg);
          _threads[peer]?.add(list);
          touched.add(peer);
          acked.add(r['message_id'] as String);
          if (sender != me) delivered.add(r['message_id'] as String);
        }
        await _db.rpc('ack_envelopes', params: {'p_device': _engine.deviceId, 'p_message_ids': acked});
        // Tell the sender it arrived (the server stamps the time). Best effort: never blocks receiving.
        _unreportedDelivery.addAll(delivered);
        await _reportDelivered();
        _social.add(null);
        if (rows.length == 100) unawaited(_drain());
      })
      .catchError((_) {});

  /// Messages stored on this phone whose "delivered" receipt has not reached the server yet (offline, timeout): retried.
  final _unreportedDelivery = <String>{};

  Future<void> _reportDelivered() async {
    if (_unreportedDelivery.isEmpty) return;
    final ids = _unreportedDelivery.toList();
    try {
      await _db.rpc('mark_delivered', params: {'p_message_ids': ids});
      _unreportedDelivery.removeAll(ids);
    } catch (_) {
      /* kept: sent again on the next sync */
    }
  }

  /// Applies an edit or delete to the local copy of the thread. Ignored unless [sender] wrote the target.
  Future<List<ChatMessage>> _applyControl(String me, String peer, String sender, SecurePayload p) {
    final target = p.editTarget ?? p.deleteTarget!;
    return _vault.update(me, peer, (x) {
      if (x.id != target || x.senderId != sender || x.deleted) return x;
      if (p.deleteTarget != null) {
        // Newer apps only delete for everyone within 7 days (an hour of slack for clocks).
        if (p.sentAt.difference(x.createdAt) > ChatMessage.everyoneWindow + const Duration(hours: 1)) return x;
        return x.asDeleted();
      }
      if (x.content == null || x.isVoice || x.isImage) return x;
      return x.withEditedText(p.text ?? '');
    });
  }

  static DateTime? _ts(Object? v) => v == null ? null : DateTime.tryParse(v as String)?.toLocal();

  /// The other person's phone reported delivery, reading or playing: update our copy (and the sender's ticks).
  Future<void> _onReadReceipt(Map<String, dynamic> row) async {
    final delivered = _ts(row['delivered_at']), read = _ts(row['read_at']), listened = _ts(row['listened_at']);
    final isRead = row['is_read'] == true;
    if (!isRead && delivered == null && listened == null) return;
    final me = _me;
    final peer = row['receiver_id'] as String;
    final id = row['id'] as String;
    final list = await _vault.update(
      me,
      peer,
      (m) => m.id == id ? m.copyWith(isRead: isRead || m.isRead, deliveredAt: delivered, readAt: read, listenedAt: listened) : m,
    );
    _threads[peer]?.add(list);
  }

  /// Catches up on receipts missed while this phone was offline (the live feed only covers the time it was open).
  Future<void> _syncReceipts(String peerId) async {
    try {
      final me = _me;
      final rows = await _db
          .from('messages')
          .select('id, is_read, delivered_at, read_at, listened_at')
          .eq('sender_id', me)
          .eq('receiver_id', peerId)
          .eq('kind', 0)
          .order('created_at', ascending: false)
          .limit(500);
      if (rows.isEmpty) return;
      final byId = {for (final r in rows) r['id'] as String: r};
      final list = await _vault.update(me, peerId, (m) {
        final r = byId[m.id];
        if (r == null || m.senderId != me) return m;
        final isRead = r['is_read'] == true;
        final d = _ts(r['delivered_at']), rd = _ts(r['read_at']), ls = _ts(r['listened_at']);
        if (m.isRead == isRead && m.deliveredAt == d && m.readAt == rd && m.listenedAt == ls) return m;
        return m.copyWith(isRead: isRead || m.isRead, deliveredAt: d, readAt: rd, listenedAt: ls);
      });
      _threads[peerId]?.add(list);
    } catch (_) {
      /* offline: the next open tries again */
    }
  }

  @override
  Future<void> markListened(String messageId) async {
    try {
      await _db.rpc('mark_listened', params: {'p_message_id': messageId});
    } catch (_) {}
  }

  // ------------------------------------------------------------- profile ----

  @override
  Future<PublicProfile?> myProfile() => _guard(() async {
    final me = _me;
    final row =
        (await _cachedRows('me:$me', () async => [await _db.from('profiles').select().eq('id', me).maybeSingle()])).first
            as Map<String, dynamic>?;
    if (row == null) return null;
    return PublicProfile.fromProfileRow(row, resolve: _mediaUrl);
  });

  @override
  Future<PrivateProfile> myPrivateProfile() => privateProfileOf(_me);

  @override
  Future<void> acknowledgeStandards(String version) =>
      _guard(() => _db.rpc('acknowledge_standards', params: {'p_version': version}));

  @override
  Future<void> createProfile({required String fullName, required String city, required ProfilePatch details}) => _guard(() async {
    final me = _me;
    final exists = await _db.from('profiles').select('id').eq('id', me).maybeSingle();
    final fields = {ProfilePatch.fullName: fullName, ProfilePatch.city: city, ...details.fields};
    if (exists == null) {
      // Age is computed server-side from the (locked) date of birth.
      await _db.from('profiles').insert({'id': me, ...fields});
    } else {
      await _db.from('profiles').update(fields).eq('id', me);
    }
    unawaited(_ready().catchError((_) {}));
  });

  @override
  Future<void> updateProfile(ProfilePatch patch) => _guard(() async {
    if (patch.fields.isEmpty) return;
    await _db.from('profiles').update(patch.fields).eq('id', _me);
  });

  @override
  Future<void> completeOnboarding() => _guard(() => _db.rpc('complete_onboarding'));

  @override
  Future<List<PhotoSlot>> photoSlots() => _guard(() async {
    final rows = (await _db.rpc('my_photo_slots') as List).cast<Map<String, dynamic>>();
    return [
      for (final r in rows)
        PhotoSlot(mediaId: r['media_id'] as String, url: _mediaUrl(r['media_id'] as String), pending: r['status'] == 'pending'),
    ];
  });

  @override
  Future<ImageUploadStatus> uploadPhoto(Uint8List bytes, {required String mime, String? replaces}) =>
      _guard(() => _uploadPhoto(bytes, 'photo', mime: mime, replaces: replaces));

  @override
  Future<void> removePhoto(String mediaId) => _guard(() async {
    try {
      // Deletes the stored object immediately (storage hygiene).
      await _db.functions.invoke('photo-remove', body: {'media_id': mediaId});
      await _forgetMedia([mediaId]);
    } on FunctionException catch (e) {
      if (e.status == 409) {
        throw const AppException(AppErrorCode.photoMinimum, 'Profiles need 4 photos. Replace this photo instead of removing it.');
      }
      throw const AppException(AppErrorCode.unknown, 'That photo couldn’t be removed. Try again.');
    }
  });

  @override
  Future<void> reorderPhotos(List<String> mediaIds) => _guard(() => _db.rpc('reorder_photos', params: {'p_order': mediaIds}));

  @override
  Future<PublicProfile> profileCard(String userId) => _guard(() async {
    final rows = (await _db.rpc('get_profile_card', params: {'p_id': userId}) as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) throw const AppException(AppErrorCode.notConnected, 'This profile isn’t available.');
    return PublicProfile.fromFeedRow(rows.first, resolve: _mediaUrl);
  });

  @override
  Future<SwipeOutcome> replyToPrompt(String targetId, String promptId, String text) => _guard(() async {
    final result =
        await _db.rpc('send_prompt_reply', params: {'p_receiver': targetId, 'p_prompt_id': promptId, 'p_text': text}) as String;
    if (result == 'matched') {
      // Already mutual: the reply becomes a real (end-to-end encrypted) message.
      try {
        await sendText(targetId, text);
      } catch (_) {}
      return SwipeOutcome.matched;
    }
    return SwipeOutcome.requested;
  });

  // --------------------------------------------------------- suggestions ----

  @override
  Future<List<Suggestion>> suggestions({String section = 'main', int limit = 10, List<String> exclude = const []}) =>
      _guard(() async {
        final rows = (await _db.rpc(
          'get_suggestions',
          params: {'p_section': section, 'p_limit': limit, 'p_exclude': exclude},
        ) as List).cast<Map<String, dynamic>>();
        return [
          for (final r in rows)
            Suggestion(
              profile: PublicProfile.fromFeedRow(r, resolve: _mediaUrl),
              compatibility: (r['compatibility'] as num).toInt(),
              reasons: ((r['reasons'] as List?) ?? const [])
                  .map((e) => SuggestionReason.fromJson((e as Map).cast<String, dynamic>()))
                  .toList(),
              section: r['section'] as String? ?? section,
            ),
        ];
      });

  @override
  Future<SuggestionStatus> suggestionStatus() => _guard(() async {
    final r = ((await _db.rpc('suggestion_status') as List).first as Map).cast<String, dynamic>();
    return SuggestionStatus(
      dailyLimit: (r['daily_limit'] as num).toInt(),
      shownToday: (r['shown_today'] as num).toInt(),
      remaining: (r['remaining'] as num).toInt(),
      resetsAt: r['resets_at'] == null ? null : DateTime.parse(r['resets_at'] as String).toLocal(),
    );
  });

  // ----------------------------------------------------- profile updates ----

  @override
  Future<List<ProfileUpdate>> profileUpdates() => _guard(() async {
    final rows = await _db.rpc('my_profile_updates') as List;
    return [for (final r in rows) ProfileUpdate.fromJson((r as Map).cast<String, dynamic>())];
  });

  @override
  Future<void> markProfileUpdateSeen(String key) =>
      _guard(() async => await _db.rpc('mark_profile_update_seen', params: {'p_key': key}));

  @override
  Future<void> dismissProfileUpdate(String key) =>
      _guard(() async => await _db.rpc('dismiss_profile_update', params: {'p_key': key}));

  // ------------------------------------------------------------- music ----

  @override
  Future<MusicState> musicState() => _guard(() async {
    final rows = (await _db.rpc('my_music') as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return MusicState.disconnected;
    final r = rows.first;
    return MusicState(
      status: r['status'] == 'reauth_required' ? MusicStatus.reauthRequired : MusicStatus.active,
      artists: ((r['artists'] as List?) ?? const [])
          .map((e) => MusicArtist.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      syncedAt: r['synced_at'] == null ? null : DateTime.parse(r['synced_at'] as String).toLocal(),
      topTracks: ((r['top_tracks'] as List?) ?? const [])
          .map((e) => MusicTrack.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      recentTracks: ((r['recent_tracks'] as List?) ?? const [])
          .map((e) => MusicTrack.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      showTopTracks: (r['show_top_tracks'] as bool?) ?? true,
      showRecent: (r['show_recent'] as bool?) ?? true,
      recentScope: (r['recent_scope'] as bool?) ?? false,
    );
  });

  /// Tokens stay on this phone (secure storage), one set per signed-in user.
  String get _spotifyKey => 'vouby_spotify_tokens_$_me';

  Future<void> _saveTokens(SpotifyTokens t) =>
      _kv.write(_spotifyKey, jsonEncode({'a': t.access, 'r': t.refresh, 'e': t.expiresAt.toIso8601String(), 's': t.scope}));

  Future<SpotifyTokens?> _loadTokens() async {
    try {
      final raw = await _kv.read(_spotifyKey);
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
    await _db.rpc(
      'store_my_music',
      params: {
        'p_artists': [for (final a in data.artists) a.toJson()],
        'p_tracks': [for (final t in data.tracks) t.toJson()],
        'p_recent': data.recent == null ? null : [for (final t in data.recent!) t.toJson()],
        'p_scopes': tokens.scope,
      },
    );
  }

  /// With a Spotify app ID in the build: the phone signs in to Spotify itself (PKCE, no server secret).
  /// Otherwise the older server flow.
  @override
  Future<Uri> musicAuthorizeUrl() => _guard(() async {
    // Spotify is off (see integrations/spotify_future): no sign-in, no call to Spotify or to music-connect.
    if (!spotifyEnabled) throw const AppException(AppErrorCode.unknown, 'Spotify isn’t available.');
    final sp = _spotify;
    if (sp != null) {
      final tokens = await sp.connect();
      await _saveTokens(tokens);
      await _importSpotify(sp, tokens);
      return Uri.parse('vouby-demo://music-connected');
    }
    try {
      final res = await _db.functions.invoke('music-connect', body: const {});
      return Uri.parse((res.data as Map)['url'] as String);
    } on FunctionException catch (e) {
      throw AppException(
        e.status == 429 ? AppErrorCode.rateLimited : AppErrorCode.unknown,
        e.status == 503 ? 'Spotify isn’t available right now.' : 'Couldn’t start Spotify. Try again.',
      );
    }
  });

  @override
  Future<MusicSyncResult> syncMusic({bool force = false}) => _guard(() async {
    if (!spotifyEnabled) return MusicSyncResult.cached; // Spotify is off: nothing to import, no call to music-sync
    final sp = _spotify;
    final tokens0 = sp == null ? null : await _loadTokens();
    if (sp != null && tokens0 != null) {
      final state = await musicState();
      if (!state.connected) return MusicSyncResult.disconnected;
      final synced = state.syncedAt;
      if (!force && synced != null && DateTime.now().difference(synced) < const Duration(hours: 1)) {
        return MusicSyncResult.cached;
      }
      try {
        var tokens = tokens0;
        if (tokens.expired) {
          tokens = await sp.refresh(tokens);
          await _saveTokens(tokens);
        }
        await _importSpotify(sp, tokens);
        return MusicSyncResult.synced;
      } on SpotifyReauthRequired {
        return MusicSyncResult.reauthRequired;
      }
    }
    try {
      final res = await _db.functions.invoke('music-sync', body: {'action': 'sync', 'force': force});
      return switch ((res.data as Map)['status']) {
        'synced' => MusicSyncResult.synced,
        'reauth_required' => MusicSyncResult.reauthRequired,
        'disconnected' => MusicSyncResult.disconnected,
        _ => MusicSyncResult.cached,
      };
    } on FunctionException {
      return MusicSyncResult.cached; // keep showing the stored list
    }
  });

  // ---------------------------------------------------------------- chat backup ----

  @override
  Future<ChatBackupInfo?> chatBackupInfo() => _guard(() async {
    final me = _me;
    final row = await _db.from('chat_backups').select('updated_at, bytes, chats').eq('user_id', me).maybeSingle();
    return row == null ? null : ChatBackupInfo.fromRow(row);
  });

  @override
  Future<({Uint8List bytes, int chats})> exportChatHistory() => _guard(() async {
    final entries = await _vault.exportEntries(_me);
    return (
      bytes: Uint8List.fromList(utf8.encode(jsonEncode({'v': 1, 'entries': entries}))),
      chats: MessageVault.chatCount(entries),
    );
  });

  @override
  Future<int> importChatHistory(Uint8List plain) => _guard(() async {
    final m = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    final entries = ((m['entries'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    final restored = await _vault.importEntries(_me, entries);
    // A restored chat brings its call history back too (the "chat cleared" mark only hides calls from before the delete).
    final prefs = await _prefs();
    for (final e in entries.entries) {
      if (e.key == '_seen') continue;
      try {
        if ((jsonDecode(e.value) as List).isNotEmpty) await prefs?.remove(_clearedKey(_me, e.key));
      } catch (_) {}
    }
    _social.add(null);
    return restored;
  });

  @override
  Future<void> uploadChatBackup(Uint8List locked, {required int chats}) => _guard(() async {
    final me = _me;
    await _db.storage
        .from('chat_backups')
        .uploadBinary(
          '$me/backup.bin',
          locked,
          fileOptions: const FileOptions(upsert: true, contentType: 'application/octet-stream'),
        );
    await _db.from('chat_backups').upsert({
      'user_id': me,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'bytes': locked.length,
      'chats': chats,
      'format': 1,
    });
  });

  @override
  Future<Uint8List?> downloadChatBackup() => _guard(() async {
    try {
      return await _db.storage.from('chat_backups').download('$_me/backup.bin');
    } on StorageException catch (e) {
      if ('${e.statusCode}' == '404' || '${e.statusCode}' == '400') return null;
      rethrow;
    }
  });

  @override
  Future<MusicTaste> musicTasteOf(String userId) =>
      _guard(() async => MusicTaste.fromJson(await _db.rpc('music_taste_of', params: {'p_user': userId})));

  @override
  Future<void> saveMusicTaste(MusicTaste taste) => _guard(() async {
    await _db.rpc(
      'save_music_taste',
      params: {
        'p_artists': [for (final a in taste.artists) a.toJson()],
        'p_songs': [for (final s in taste.songs) s.toJson()],
      },
    );
  });

  @override
  Future<MusicSearchResult> searchMusic(String query) => _guard(() async {
    if (!spotifyEnabled) return const MusicSearchResult(); // the Spotify catalogue search (music-pick) is off
    try {
      final res = await _db.functions.invoke('music-pick', body: {'action': 'search', 'q': query});
      final m = res.data as Map;
      return MusicSearchResult(
        artists: [for (final e in (m['artists'] as List? ?? const [])) MusicArtist.fromJson((e as Map).cast<String, dynamic>())],
        tracks: [for (final e in (m['tracks'] as List? ?? const [])) MusicTrack.fromJson((e as Map).cast<String, dynamic>())],
      );
    } on FunctionException catch (e) {
      throw AppException(
        e.status == 429 ? AppErrorCode.rateLimited : AppErrorCode.unknown,
        e.status == 503 ? 'Music search isn’t available right now.' : 'Couldn’t search. Try again.',
      );
    }
  });

  @override
  Future<void> saveMusicPicks({required List<MusicArtist> artists, required List<MusicTrack> tracks}) => _guard(() async {
    if (!spotifyEnabled) throw const AppException(AppErrorCode.unknown, 'Spotify isn’t available.');
    try {
      await _db.functions.invoke(
        'music-pick',
        body: {
          'action': 'save',
          'artist_ids': [for (final a in artists) a.id],
          'track_ids': [for (final t in tracks) t.id],
        },
      );
    } on FunctionException catch (e) {
      throw AppException(
        e.status == 429 ? AppErrorCode.rateLimited : AppErrorCode.unknown,
        'Couldn’t save your picks. Try again.',
      );
    }
  });

  @override
  Future<void> setArtistVisibility(String artistId, {required bool visible}) =>
      _guard(() => _db.rpc('set_music_artist_visibility', params: {'p_artist_id': artistId, 'p_visible': visible}));

  @override
  Future<void> setMusicSectionVisibility(String section, {required bool visible}) =>
      _guard(() => _db.rpc('set_music_section_visibility', params: {'p_section': section, 'p_visible': visible}));

  @override
  Future<void> disconnectMusic() => _guard(() async {
    await _kv.delete(_spotifyKey);
    await _db.rpc('disconnect_music');
  });

  /// Upload to quarantine, then the server validates, strips metadata,
  /// moderates, encrypts and publishes. The original is deleted.
  Future<ImageUploadStatus> _uploadPhoto(
    Uint8List bytes,
    String kind, {
    String? requestId,
    String mime = 'image/jpeg',
    String? replaces,
  }) async {
    final ext = switch (mime) {
      'image/webp' => 'webp',
      'image/png' => 'png',
      _ => 'jpg',
    };
    final path = '$_me/${_uuid.v4()}.$ext';
    await _db.storage
        .from('uploads_quarantine')
        .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: mime, upsert: false));
    try {
      final res = await _db.functions.invoke(
        'process-image',
        body: {'path': path, 'kind': kind, 'request_id': ?requestId, 'replaces': ?replaces},
      );
      final status = (res.data as Map)['status'];
      if (replaces != null) unawaited(_forgetMedia([replaces])); // the replaced photo is deleted on the server
      return status == 'approved' ? ImageUploadStatus.approved : ImageUploadStatus.pending;
    } on FunctionException catch (e) {
      final details = e.details is Map ? (e.details as Map)['message'] as String? : null;
      throw AppException(
        e.status == 429
            ? AppErrorCode.rateLimited
            : e.status == 409
            ? AppErrorCode.photoSlotsFull
            : AppErrorCode.imageRejected,
        details ?? 'This photo couldn’t be uploaded.',
      );
    }
  }

  // ------------------------------------------------------- consent & age ----

  @override
  Future<String?> acceptedPolicyVersion() => _guard(() async => await _db.rpc('accepted_policy_version') as String?);

  @override
  Future<void> recordConsent(String version) => _guard(() => _db.rpc('record_consent', params: {'p_version': version}));

  @override
  Future<bool> hasDob() => _guard(() async => await _db.rpc('has_dob') as bool);

  @override
  Future<int> setDob(DateTime dob) => _guard(() async {
    final iso =
        '${dob.year.toString().padLeft(4, '0')}-${dob.month.toString().padLeft(2, '0')}-${dob.day.toString().padLeft(2, '0')}';
    return (await _db.rpc('set_dob', params: {'p_dob': iso}) as num).toInt();
  });

  // -------------------------------------------------------- verification ----

  @override
  Future<VerificationStatus> verificationStatus() => _guard(() async {
    final s = await _db.rpc('my_verification_status') as String;
    return VerificationStatus.values.firstWhere((v) => v.name == s, orElse: () => VerificationStatus.none);
  });

  /// Drops local copies of these photos (disk and decoded pictures) and refreshes the screens that show photos.
  Future<void> _forgetMedia(Iterable<String> ids) async {
    final gone = await MediaDiskCache.instance.evict(_db.auth.currentUser?.id, ids);
    if (gone.isNotEmpty) {
      dropDecodedImages();
      _social.add(null);
    }
  }

  @override
  Future<void> syncMedia() async {
    final me = _db.auth.currentUser?.id;
    if (me == null) return;
    final dropped = await MediaDiskCache.instance.reconcile(me, (ids) async {
      final res = await _db.rpc('media_gone', params: {'p_ids': ids});
      return [for (final x in (res as List? ?? const [])) '$x'];
    });
    if (dropped.isNotEmpty) _social.add(null);
  }

  @override
  Future<VerificationNotice?> verificationNotice() async {
    try {
      final rows = (await _db.rpc('my_verification_notice') as List).cast<Map>();
      if (rows.isEmpty) return null;
      final decision = rows.first['decision'] as String?;
      final reason = (rows.first['reason'] as String?)?.trim() ?? '';
      if ((decision != 'decline' && decision != 'reverify') || reason.isEmpty) return null;
      return VerificationNotice(decision: decision!, reason: reason);
    } catch (_) {
      return null; // an older server without this function: the generic message is shown
    }
  }

  @override
  Future<VerificationStart> startVerification() => _guard(() async {
    final rows = await _db.rpc('start_verification') as List;
    final r = (rows.first as Map).cast<String, dynamic>();
    return VerificationStart(requestId: r['request_id'] as String, pose: r['pose'] as String);
  });

  @override
  Future<void> submitVerificationSelfie(String requestId, Uint8List jpeg) =>
      _guard(() => _uploadPhoto(jpeg, 'selfie', requestId: requestId));

  @override
  Future<PrivateProfile> privateProfileOf(String userId) => _guard(() async {
    Future<List<dynamic>> fetch() async => [await _db.from('profile_private').select().eq('id', userId).maybeSingle()];
    final row =
        (userId == _me ? (await _cachedRows('private:$userId', fetch)).first : (await fetch()).first) as Map<String, dynamic>?;
    if (row == null) return PrivateProfile.empty;
    return PrivateProfile(
      interests: ((row['interests'] as List?) ?? const []).cast<String>(),
      gallery: ((row['gallery_urls'] as List?) ?? const []).cast<String>().map(_mediaUrl).toList(),
    );
  });

  // ---------------------------------------------------------------- deck ----

  @override
  Future<List<PublicProfile>> fetchFeed() => _guard(() async {
    // A stalled connection must never leave the deck loading forever: give up after 12 s and try once more.
    Future<List> load() async => await _db.rpc('get_feed', params: {'p_limit': 20}).timeout(const Duration(seconds: 12)) as List;
    List rows;
    try {
      rows = await load();
    } on TimeoutException {
      rows = await load();
    }
    return rows.cast<Map<String, dynamic>>().map((r) => PublicProfile.fromFeedRow(r, resolve: _mediaUrl)).toList();
  });

  @override
  Future<SwipeOutcome> swipe(String targetId, {required bool follow}) => _guard(() async {
    final result = await _db.rpc(
      'swipe_profile',
      params: {'p_target': targetId, 'p_action': follow ? 'follow_requested' : 'pass'},
    ) as String;
    return switch (result) {
      'matched' => SwipeOutcome.matched,
      'requested' => SwipeOutcome.requested,
      _ => SwipeOutcome.passed,
    };
  });

  // --------------------------------------------------------------- plans ----

  @override
  Future<PlanLimits> planLimits() => _guard(() async {
    final rows = await _db.rpc('my_limits') as List;
    if (rows.isEmpty) return const PlanLimits();
    return PlanLimits.fromJson((rows.first as Map).cast<String, dynamic>());
  });

  @override
  Future<String?> rewindLastPass() => _guard(() async => await _db.rpc('rewind_last_pass') as String?);

  @override
  Future<void> recordProfileView(String userId) async {
    // Best effort: a missed view must never get in the way of opening a profile.
    try {
      await _db.rpc('record_profile_view', params: {'target_user_id': userId});
    } catch (_) {}
  }

  @override
  Future<List<ProfileViewer>> profileViewers() => _guard(() async {
    List<Map<String, dynamic>> rows;
    try {
      rows = (await _db.rpc('my_profile_viewers_v2') as List).cast<Map<String, dynamic>>();
    } on PostgrestException {
      // The v2 function is not on this database yet: the original list (empty on Free).
      rows = (await _db.rpc('my_profile_viewers') as List).cast<Map<String, dynamic>>();
    }
    return rows.map((r) => ProfileViewer.fromRow(r, resolve: _mediaUrl)).toList();
  });

  @override
  Future<int> viewerCount() => _guard(() async => ((await _db.rpc('my_viewer_count')) as num?)?.toInt() ?? 0);

  @override
  Future<void> setIncognito(bool on) => _guard(() => _db.rpc('set_incognito', params: {'p_on': on}));

  @override
  Future<SpotlightStatus> spotlightStatus() => _guard(() async {
    final rows = await _db.rpc('my_spotlight_status') as List;
    if (rows.isEmpty) return const SpotlightStatus();
    return SpotlightStatus.fromJson((rows.first as Map).cast<String, dynamic>());
  });

  @override
  Future<DateTime> activateSpotlight(String district) => _guard(() async {
    final v = await _db.rpc('activate_district_spotlight', params: {'target_district': district}) as String;
    return DateTime.parse(v).toLocal();
  });

  // ------------------------------------------------------------ requests ----

  static const _senderJoin = 'sender:profiles!swipes_and_requests_sender_id_fkey(*)';
  static const _receiverJoin = 'receiver:profiles!swipes_and_requests_receiver_id_fkey(*)';

  @override
  Future<IncomingRequests> incomingRequests() => _guard(() async {
    final count = (await _db.rpc('incoming_request_count') as num).toInt();
    final rows = await _db
        .from('swipes_and_requests')
        .select('id, created_at, intro_prompt_id, intro_text, $_senderJoin')
        .eq('receiver_id', _me)
        .eq('action', 'follow_requested')
        .order('created_at', ascending: false);
    return IncomingRequests(
      count: count,
      requests: [
        for (final r in rows)
          if (r['sender'] != null)
            FollowRequest(
              id: r['id'] as String,
              sender: PublicProfile.fromProfileRow(r['sender'] as Map<String, dynamic>, resolve: _mediaUrl),
              createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
              introPromptId: r['intro_prompt_id'] as String?,
              introText: r['intro_text'] as String?,
            ),
      ],
    );
  });

  @override
  Future<void> respondToRequest(String requestId, {required bool accept}) =>
      _guard(() => _db.rpc('respond_to_request', params: {'p_request_id': requestId, 'p_accept': accept}));

  @override
  Future<List<Connection>> connections() => _guard(() async {
    final me = _me;
    final rows = (await _cachedRows(
      'connections:$me',
      () async => await _db
          .from('swipes_and_requests')
          .select('created_at, responded_at, sender_id, intro_prompt_id, intro_text, $_senderJoin, $_receiverJoin')
          .eq('action', 'accepted')
          .or('sender_id.eq.$me,receiver_id.eq.$me')
          .order('responded_at', ascending: false),
    )).cast<Map<String, dynamic>>();

    // One card per person, even when both directions were stored; remember who followed whom.
    final first = <String, Map<String, dynamic>>{};
    final iFollow = <String>{}, followsMe = <String>{};
    for (final r in rows) {
      final peerRow = (r['sender_id'] == me ? r['receiver'] : r['sender']) as Map<String, dynamic>?;
      if (peerRow == null) continue; // blocked: profile hidden by RLS
      final id = peerRow['id'] as String;
      first.putIfAbsent(id, () => r);
      (r['sender_id'] == me ? iFollow : followsMe).add(id);
    }
    final calls = await _callsByPeer(me);
    final prefs = await _prefs();
    String? previewOf(ChatMessage? last) => last == null
        ? null
        : (last.isImage
              ? ((last.content ?? '').trim().isEmpty || last.viewOnce ? '📷 Photo' : '📷 ${last.content!.trim()}')
              : last.isVoice
              ? '🎤 Voice note'
              : last.deleted
              ? 'Message deleted'
              : last.content);
    final out = <Connection>[];
    for (final entry in first.entries) {
      final r = entry.value;
      final peerRow = (r['sender_id'] == me ? r['receiver'] : r['sender']) as Map<String, dynamic>;
      final peer = PublicProfile.fromProfileRow(peerRow, resolve: _mediaUrl);
      // Remember the first name on this phone: if the person deletes their account later, the kept chat still shows it.
      if (prefs != null && prefs.getString(_nameKey(me, peer.id)) != peer.firstName) {
        await prefs.setString(_nameKey(me, peer.id), peer.firstName);
      }
      final thread = await _vault.load(me, peer.id);
      final last = thread.isEmpty ? null : thread.last;
      out.add(
        Connection(
          profile: peer,
          connectedAt: DateTime.parse((r['responded_at'] ?? r['created_at']) as String).toLocal(),
          lastAt: last?.createdAt,
          iFollow: iFollow.contains(peer.id),
          followsMe: followsMe.contains(peer.id),
          lastMessage: last == null
              ? null
              : (last.isImage
                    ? ((last.content ?? '').trim().isEmpty || last.viewOnce ? '📷 Photo' : '📷 ${last.content!.trim()}')
                    : last.isVoice
                    ? '🎤 Voice note'
                    : last.deleted
                    ? 'Message deleted'
                    : last.content),
          unread: thread.where((m) => m.receiverId == me && !m.isRead).length,
          introPromptId: r['intro_prompt_id'] as String?,
          introText: r['intro_text'] as String?,
          introFromMe: r['sender_id'] == me,
        ).withCalls(
          CallSummary.of(_callsAfterClear(calls[peer.id] ?? const [], prefs, me, peer.id), _callsSeenAt(prefs, me, peer.id)),
        ),
      );
    }
    out.addAll(await _deletedConnections(me, prefs, {for (final c in out) c.profile.id}, previewOf));
    return out;
  });

  static String _nameKey(String me, String peer) => 'peer_name_${me}_$peer';

  /// Chats with people who deleted their account: the history is on this phone, so it stays. Only when there is a history
  /// to keep (a person deleted before you ever chatted leaves nothing to show).
  Future<List<Connection>> _deletedConnections(
    String me,
    SharedPreferences? prefs,
    Set<String> shown,
    String? Function(ChatMessage?) previewOf,
  ) async {
    try {
      final rows = await _db
          .from('deleted_peers')
          .select('peer_id, deleted_at')
          .eq('owner_id', me)
          .timeout(const Duration(seconds: 5));
      final out = <Connection>[];
      for (final r in rows) {
        final id = r['peer_id'] as String;
        if (shown.contains(id)) continue;
        final thread = await _vault.load(me, id);
        if (thread.isEmpty) continue;
        final last = thread.last;
        out.add(
          Connection(
            profile: PublicProfile.deleted(id, name: prefs?.getString(_nameKey(me, id))),
            connectedAt: DateTime.parse(r['deleted_at'] as String).toLocal(),
            lastAt: last.createdAt,
            lastMessage: previewOf(last),
            unread: thread.where((m) => m.receiverId == me && !m.isRead).length,
          ),
        );
      }
      return out;
    } catch (_) {
      return const []; // the table is not there yet (older server) or the network failed: the chat list shows what it can
    }
  }

  @override
  Future<void> removeDeletedChat(String peerId) => _guard(() async {
    final me = _me;
    await _db.from('deleted_peers').delete().eq('owner_id', me).eq('peer_id', peerId);
    await _vault.deleteThread(me, peerId);
    _threads.remove(peerId);
    _social.add(null);
  });

  static String _clearedKey(String me, String peer) => 'chat_cleared_${me}_$peer';

  @override
  Future<void> deleteChat(String peerId) => _guard(() async {
    final me = _me;
    await _vault.deleteThread(me, peerId);
    _threads[peerId]?.add(const <ChatMessage>[]);
    // Calls live on the server and are not mine to delete: remember when this chat was cleared and hide older ones.
    await (await _prefs())?.setInt(_clearedKey(me, peerId), DateTime.now().millisecondsSinceEpoch);
    try {
      await _db.from('deleted_peers').delete().eq('owner_id', me).eq('peer_id', peerId);
    } catch (_) {}
    _social.add(null);
  });

  // ------------------------------------------------------------- call logs ----

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  static String _seenKey(String me, String peer) => 'calls_seen_${me}_$peer';

  /// Calls that happened after "Delete chat" cleared this conversation.
  List<CallLog> _callsAfterClear(List<CallLog> all, SharedPreferences? prefs, String me, String peer) {
    final ms = prefs?.getInt(_clearedKey(me, peer));
    if (ms == null) return all;
    final at = DateTime.fromMillisecondsSinceEpoch(ms);
    return [
      for (final c in all)
        if (c.createdAt.isAfter(at)) c,
    ];
  }

  DateTime? _callsSeenAt(SharedPreferences? prefs, String me, String peer) {
    final ms = prefs?.getInt(_seenKey(me, peer));
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// The finished calls I am in, grouped by the other person (one query for the whole chats list; row-level security
  /// already limits it to my calls). A failure only means the list shows messages alone.
  Future<Map<String, List<CallLog>>> _callsByPeer(String me) async {
    try {
      final rows = (await _cachedRows(
        'calls:$me',
        () async => await _db
            .from('voice_calls')
            .select('id, caller_id, callee_id, state, created_at, answered_at, ended_at')
            .or('caller_id.eq.$me,callee_id.eq.$me')
            .order('created_at', ascending: false)
            .limit(300),
      )).cast<Map<String, dynamic>>();
      final out = <String, List<CallLog>>{};
      final now = DateTime.now();
      for (final r in rows) {
        var state = r['state'] as String?;
        final created = DateTime.parse(r['created_at'] as String);
        // Same rule as the chat_calls function: a call left ringing for over a minute counts as missed.
        if (state == 'ringing' && now.difference(created.toLocal()) > const Duration(seconds: 60)) state = 'missed';
        if (state == 'ringing' || state == 'accepted') continue;
        final peer = (r['caller_id'] == me ? r['callee_id'] : r['caller_id']) as String;
        (out[peer] ??= []).add(CallLog.fromRow({...r, 'state': state}, me));
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<List<CallLog>> chatCalls(String peerId, {DateTime? before}) => _guard(() async {
    final me = _me;
    final rows = await _db.rpc(
      'chat_calls',
      params: {
        'p_peer': peerId,
        'p_before': (before ?? DateTime.now().add(const Duration(minutes: 1))).toUtc().toIso8601String(),
        'p_limit': 50,
      },
    );
    final all = [for (final r in rows as List) CallLog.fromRow(Map<String, dynamic>.from(r as Map), me)];
    // "Delete chat" clears the call history too: only calls after it show (until the chat is restored from a backup).
    return _callsAfterClear(all, await _prefs(), me, peerId);
  });

  @override
  Stream<void> callChanges() => _db.from('voice_calls').stream(primaryKey: ['id']).skip(1).map((_) {});

  @override
  Future<void> markCallsSeen(String peerId) async {
    final me = _me;
    final prefs = await _prefs();
    await prefs?.setInt(_seenKey(me, peerId), DateTime.now().millisecondsSinceEpoch);
    _social.add(null);
  }

  // ----------------------------------------------------------- presence ----

  final _presenceChannels = <String, RealtimeChannel>{};
  final _presenceListeners = <String, int>{};
  final _presenceCtl = <String, StreamController<PeerState>>{};

  /// One private broadcast channel per chat: only the two connected people can join
  /// (database rule chat_topic_allowed). Nothing sent on it is stored.
  RealtimeChannel _presenceChannel(String peerId) {
    return _presenceChannels.putIfAbsent(peerId, () {
      final me = _me;
      final ctl = _presenceCtl.putIfAbsent(peerId, () => StreamController<PeerState>.broadcast());
      final ch = _db.channel('chat:${_pairKey(me, peerId)}', opts: const RealtimeChannelConfig(private: true));
      ch.onBroadcast(
        event: 'state',
        callback: (p) {
          final data = (p['payload'] is Map ? p['payload'] : p) as Map;
          if (data['from'] == peerId) ctl.add(PeerState.parse(data['state']));
        },
      );
      ch.subscribe();
      return ch;
    });
  }

  @override
  Stream<PeerState> watchPeerState(String peerId) {
    late StreamController<PeerState> out;
    StreamSubscription<PeerState>? sub;
    out = StreamController<PeerState>(
      onListen: () {
        _presenceListeners[peerId] = (_presenceListeners[peerId] ?? 0) + 1;
        _presenceChannel(peerId);
        sub = _presenceCtl[peerId]!.stream.listen(out.add, onError: out.addError);
      },
      onCancel: () async {
        await sub?.cancel();
        final left = (_presenceListeners[peerId] ?? 1) - 1;
        _presenceListeners[peerId] = left;
        if (left <= 0) {
          final ch = _presenceChannels.remove(peerId);
          _presenceListeners.remove(peerId);
          if (ch != null) await _db.removeChannel(ch);
        }
      },
    );
    return out.stream;
  }

  @override
  Future<void> sendPeerState(String peerId, PeerState state) async {
    try {
      if (currentUserId == null) return;
      await _presenceChannel(peerId).sendBroadcastMessage(event: 'state', payload: {'from': _me, 'state': state.name});
    } catch (_) {} // a lost signal is harmless: the other side clears it on its own
  }

  @override
  Future<void> syncInbox() async {
    if (currentUserId == null) return;
    try {
      await _ready();
      await _drain();
      await _reportDelivered();
      // The live feed can silently drop (weak network): re-read the ticks of every chat that is on screen.
      for (final e in _threads.entries.toList()) {
        if (e.value.hasListener) unawaited(_syncReceipts(e.key));
      }
    } catch (_) {}
  }

  @override
  Stream<void> socialChanges() {
    final controller = StreamController<void>.broadcast();
    final me = currentUserId;
    if (me == null) return controller.stream;
    final channel = _db.channel('social:$me');
    for (final column in ['sender_id', 'receiver_id']) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'swipes_and_requests',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: column, value: me),
        callback: (_) => controller.add(null),
      );
    }
    // Anything new in my notifications (verified, call opened, request…) refreshes the app at once.
    channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'user_notifications',
      filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: me),
      callback: (_) => controller.add(null),
    );
    // Someone I chatted with deleted their account: the chat switches to its "deleted account" view at once.
    channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'deleted_peers',
      filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'owner_id', value: me),
      callback: (_) => controller.add(null),
    );
    // A photo deleted anywhere (its owner, staff, account deletion, cleanup): drop the copy kept on this phone now.
    channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'media_tombstones',
      callback: (p) {
        final id = p.newRecord['media_id'];
        if (id is String) unawaited(_forgetMedia([id]));
      },
    );
    channel.subscribe();
    final sub = _social.stream.listen(controller.add);
    unawaited(_ready().catchError((_) {}));
    controller.onCancel = () async {
      await sub.cancel();
      await _db.removeChannel(channel);
    };
    return controller.stream;
  }

  @override
  Future<bool> serverPremium() async => (await accessStatus()).hasChatAccess;

  @override
  Future<String> paymentsMode() => _guard(() async => (await _db.rpc('payments_mode') as String?) ?? 'live');

  @override
  Future<void> demoActivatePlan([PlanTier tier = PlanTier.peek]) => _guard(() async {
    try {
      try {
        await _db.rpc('demo_activate_plan', params: {'p_tier': tier.name});
      } on PostgrestException catch (e) {
        // The plan function is not on this database yet: the original demo purchase (Peek only).
        if (e.code != 'PGRST202' || tier != PlanTier.peek) rethrow;
        await _db.rpc('demo_activate_fast_track');
      }
    } on PostgrestException catch (e) {
      if (e.hint == 'DEMO_PAYMENTS_OFF') {
        throw const AppException(AppErrorCode.unknown, 'Payments aren’t open yet.');
      }
      rethrow;
    }
  });

  @override
  Future<UpgradeQuote> upgradeQuote() => _guard(() async {
    try {
      final rows = await _db.rpc('plan_upgrade_quote', params: {'p_target': 'spotlight'}) as List;
      if (rows.isEmpty) return const UpgradeQuote();
      return UpgradeQuote.fromJson((rows.first as Map).cast<String, dynamic>());
    } on PostgrestException catch (e) {
      // Not on this database yet: no upgrade offered, the normal purchase flow stays.
      if (e.code == 'PGRST202') return const UpgradeQuote();
      rethrow;
    }
  });

  // -------------------------------------------------------------- access ----

  @override
  Future<AccessStatus> accessStatus() => _guard(() async {
    final rows = await _db.rpc('my_access_status') as List;
    if (rows.isEmpty) return const AccessStatus();
    return AccessStatus.fromJson((rows.first as Map).cast<String, dynamic>());
  });

  @override
  Future<MyPremium?> myPremium() => _guard(() async {
    final rows = await _db.rpc('my_premium') as List;
    if (rows.isEmpty) return null;
    return MyPremium.fromJson((rows.first as Map).cast<String, dynamic>());
  });

  @override
  Future<void> markAccessNoticeSeen(String kind) =>
      _guard(() async => await _db.rpc('mark_access_notice_seen', params: {'p_kind': kind}));

  @override
  Future<List<AppNotification>> notifications() => _guard(() async {
    final rows = await _db.from('user_notifications').select().order('created_at', ascending: false).limit(50);
    return [for (final r in rows) AppNotification.fromJson(r)];
  });

  @override
  Stream<AppNotification> newNotifications() {
    late StreamController<AppNotification> out;
    RealtimeChannel? ch;
    out = StreamController<AppNotification>(
      onListen: () {
        final me = currentUserId;
        if (me == null) return;
        ch = _db.channel('notices:$me:${_uuid.v4()}')
          ..onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'user_notifications',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: me),
            callback: (p) {
              try {
                out.add(AppNotification.fromJson(p.newRecord));
              } catch (_) {}
            },
          )
          ..subscribe();
      },
      onCancel: () async {
        final c = ch;
        if (c != null) await _db.removeChannel(c);
      },
    );
    return out.stream;
  }

  @override
  Future<void> markNotificationsRead() => _guard(() async => await _db.rpc('mark_notifications_read'));

  @override
  Future<void> registerPushToken(String token) =>
      _guard(() async => await _db.rpc('register_push_token', params: {'p_token': token, 'p_platform': 'android'}));

  @override
  Future<void> unregisterPushToken(String token) =>
      _guard(() async => await _db.rpc('unregister_push_token', params: {'p_token': token}));

  @override
  Future<AccountRestriction?> myRestriction() => _guard(() async {
    final rows = await _db.rpc('my_restriction') as List;
    if (rows.isEmpty) return null;
    final r = (rows.first as Map).cast<String, dynamic>();
    return AccountRestriction(
      kind: r['kind'] as String,
      reason: r['reason'] as String,
      until: DateTime.tryParse(r['until'] as String? ?? '')?.toLocal(),
    );
  });

  // ------------------------------------------------------------- support ----

  @override
  Future<String?> supportEmail() => _guard(() async => await _db.rpc('my_support_email') as String?);

  @override
  Future<SupportTicket> submitSupportTicket({
    required SupportCategory category,
    required String subject,
    required String description,
    Uint8List? screenshotWebp,
    TicketPriority priority = TicketPriority.normal,
    String? botConversationId,
  }) => _guard(() async {
    final problem = validateTicket(subject: subject, description: description);
    if (problem != null) throw AppException(AppErrorCode.invalidInput, problem);
    // Text only: the app does not allow screenshots or images in support.
    final rows = await _db.rpc(
      'submit_support_ticket_v2',
      params: {
        'p_category': category.wire,
        'p_subject': subject,
        'p_description': description,
        'p_priority': priority.wire,
        'p_app_version': appVersionLabel(),
        'p_device_info': deviceLabel(),
        'p_bot_conversation': botConversationId,
      },
    ) as List;
    final id = (rows.first as Map)['id'] as String;
    // Staff email (if configured). The ticket is stored either way.
    unawaited(_db.functions.invoke('support-notify', body: {'ticket_id': id}).then((_) {}, onError: (_) {}));
    final row = await _db.from('support_tickets').select().eq('id', id).single();
    return SupportTicket.fromJson(row);
  });

  @override
  Future<BotConfig> supportBotConfig() =>
      _guard(() async => BotConfig.fromJson((await _db.rpc('support_bot_config') as Map).cast<String, dynamic>()));

  @override
  Future<List<FaqEntry>> supportFaqs({SupportCategory? category, String? query}) => _guard(() async {
    final rows = (await _db.rpc('support_faqs', params: {'p_category': category?.wire, 'p_q': query}) as List)
        .cast<Map<String, dynamic>>();
    return [for (final r in rows) FaqEntry.fromJson(r)];
  });

  @override
  Future<BotAnswer?> supportBotAnswer(String text, {SupportCategory? category}) => _guard(() async {
    final rows = (await _db.rpc('support_bot_answer', params: {'p_text': text, 'p_category': category?.wire}) as List)
        .cast<Map<String, dynamic>>();
    if (rows.isEmpty) return null;
    final r = rows.first;
    return BotAnswer(
      entry: FaqEntry.fromJson(r),
      related: [
        for (final x in (r['related'] as List? ?? const [])) (id: (x as Map)['id'] as String, title: x['title'] as String),
      ],
    );
  });

  @override
  Future<String> saveBotConversation(String? sessionId, List<Map<String, dynamic>> messages) =>
      _guard(() async => await _db.rpc('support_bot_save', params: {'p_session': sessionId, 'p_messages': messages}) as String);

  @override
  Future<BotConversation?> lastBotConversation() => _guard(() async {
    final rows = (await _db.rpc('support_bot_last') as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return null;
    return BotConversation(
      id: rows.first['id'] as String,
      messages: [for (final m in (rows.first['messages'] as List)) (m as Map).cast<String, dynamic>()],
    );
  });

  @override
  Future<void> reopenTicket(String ticketId) => _guard(() => _db.rpc('reopen_ticket', params: {'p_ticket': ticketId}));

  @override
  Future<void> rateTicket(String ticketId, int rating, {String? comment}) =>
      _guard(() => _db.rpc('rate_ticket', params: {'p_ticket': ticketId, 'p_rating': rating, 'p_comment': comment}));

  @override
  Future<List<TicketEvent>> ticketEvents(String ticketId) => _guard(() async {
    final rows = await _db
        .from('support_ticket_events')
        .select('status, note, created_at')
        .eq('ticket_id', ticketId)
        .order('created_at');
    // Internal steps (assigning, priority, escalation notes) are not part of what the person sees.
    return [
      for (final r in rows)
        if (!((r['note'] as String?) ?? '').startsWith('Priority:') &&
            (r['note'] as String?) != 'Assigned' &&
            (r['note'] as String?) != 'Unassigned')
          () {
            final st = TicketStatusX.fromWire(r['status'] as String);
            final internal = st == TicketStatus.escalated || st == TicketStatus.assigned;
            return TicketEvent(
              status: st,
              at: DateTime.parse(r['created_at'] as String).toLocal(),
              note: internal ? null : r['note'] as String?,
            );
          }(),
    ];
  });

  @override
  Future<List<SupportTicket>> myTickets() => _guard(() async {
    final rows = await _db.from('support_tickets').select().order('created_at', ascending: false);
    return [for (final r in rows) SupportTicket.fromJson(r)];
  });

  @override
  Future<List<TicketMessage>> ticketThread(String ticketId) => _guard(() async {
    final rows = (await _db.rpc('my_ticket_thread', params: {'p_ticket': ticketId}) as List).cast<Map<String, dynamic>>();
    return [for (final r in rows) TicketMessage.fromJson(r)];
  });

  @override
  Future<void> replyToTicket(String ticketId, String body) =>
      _guard(() => _db.rpc('reply_to_ticket', params: {'p_ticket': ticketId, 'p_body': body}));

  // ---------------------------------------------------------------- chat ----

  // -------------------------------------------------- scheduled messages ----
  // The phone encrypts the message now (exactly as for a normal send); the server stores only that ciphertext and
  // releases it at the chosen time. The plain text stays on this phone, for the list and for the chat afterwards.

  String get _schedKey => 'vouby_sched_text_v1_$_me';

  Future<Map<String, dynamic>> _schedTexts() async {
    try {
      final raw = await _kv.read(_schedKey);
      return raw == null ? {} : (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> scheduleMessage(String peerId, String text, DateTime at) => _guard(() async {
    final t = text.trim();
    if (t.isEmpty) throw const AppException(AppErrorCode.invalidInput, 'Write a message first.');
    if (!at.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      throw const AppException(AppErrorCode.invalidInput, 'Choose a time in the future.');
    }
    await _ready();
    final payload = SecurePayload(clientId: _uuid.v4(), sentAt: at, text: t);
    final envelopes = await _engine.encryptFor(peerId, payload.encode());
    try {
      await _db.rpc(
        'schedule_message',
        params: {
          'p_receiver': peerId,
          'p_client_msg_id': payload.clientId,
          'p_sender_device': _engine.deviceId,
          'p_envelopes': envelopes.map((e) => e.toJson()).toList(),
          'p_send_at': at.toUtc().toIso8601String(),
          'p_tz': at.timeZoneName,
        },
      );
    } on PostgrestException catch (e) {
      if (e.hint == 'SUBSCRIPTION_REQUIRED') {
        throw const AppException(AppErrorCode.subscriptionRequired, 'Messaging is part of Vouby Peek');
      }
      rethrow;
    }
    final texts = await _schedTexts();
    texts[payload.clientId] = {'t': t, 'p': peerId, 'at': at.toUtc().toIso8601String()};
    await _kv.write(_schedKey, jsonEncode(texts));
  });

  @override
  Future<void> cancelScheduled(String id) => _guard(() async {
    await _db.rpc('cancel_scheduled_message', params: {'p_id': id});
  });

  @override
  Future<List<ScheduledItem>> scheduledMessages({String? peerId}) => _guard(() async {
    final me = _me;
    final rows = (await _db.rpc('my_scheduled_messages', params: {'p_peer': peerId}) as List).cast<Map<String, dynamic>>();
    final texts = await _schedTexts();
    final items = <ScheduledItem>[];
    for (final r in rows) {
      final clientId = r['client_msg_id'] as String;
      final peer = r['receiver_id'] as String;
      final status = switch (r['status']) {
        'sent' => ScheduledStatus.sent,
        'failed' => ScheduledStatus.failed,
        'cancelled' => ScheduledStatus.cancelled,
        _ => ScheduledStatus.scheduled,
      };
      final text = (texts[clientId] as Map?)?['t'] as String?;
      final messageId = r['message_id'] as String?;
      final sentAt = _ts(r['sent_at']);
      // The server delivered it: put it into this phone's copy of the chat (once), so it shows as a normal message.
      if (status == ScheduledStatus.sent && messageId != null && text != null) {
        if (await _vault.markSeen(me, me, clientId)) {
          final list = await _vault.upsert(
            me,
            peer,
            ChatMessage(
              id: messageId,
              senderId: me,
              receiverId: peer,
              content: text,
              isRead: false,
              createdAt: sentAt ?? _ts(r['send_at']) ?? DateTime.now(),
            ),
          );
          _threads[peer]?.add(list);
          _social.add(null);
        }
      }
      items.add(
        ScheduledItem(
          id: r['id'] as String,
          peerId: peer,
          clientId: clientId,
          sendAt: _ts(r['send_at'])!,
          status: status,
          text: text,
          timezone: r['tz'] as String?,
          error: r['last_error'] as String?,
          messageId: messageId,
          sentAt: sentAt,
        ),
      );
    }
    // Forget plain texts for messages the server no longer lists (older than 30 days).
    final known = {for (final i in items) i.clientId};
    if (peerId == null && texts.keys.any((k) => !known.contains(k))) {
      texts.removeWhere(
        (k, v) =>
            !known.contains(k) &&
            DateTime.tryParse((v as Map)['at'] as String? ?? '')?.isBefore(DateTime.now().subtract(const Duration(days: 35))) ==
                true,
      );
      await _kv.write(_schedKey, jsonEncode(texts));
    }
    return items;
  });

  @override
  Future<Disappearing> disappearing(String peerId) => _guard(() async {
    final rows = (await _db.rpc('get_disappearing', params: {'p_peer': peerId}) as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return Disappearing.off;
    final r = rows.first;
    return Disappearing(
      seconds: (r['seconds'] as num).toInt(),
      setBy: r['set_by'] as String?,
      setAt: DateTime.parse(r['set_at'] as String).toLocal(),
    );
  });

  @override
  Future<void> setDisappearing(String peerId, int seconds) =>
      _guard(() => _db.rpc('set_disappearing', params: {'p_peer': peerId, 'p_seconds': seconds}));

  @override
  Future<void> purgeExpired(String peerId) => _guard(() => _db.rpc('purge_expired_messages', params: {'p_peer': peerId}));

  @override
  Stream<List<ChatMessage>> watchMessages(String peerId) {
    final ctl = _threads.putIfAbsent(peerId, () => StreamController<List<ChatMessage>>.broadcast());
    return Stream.multi((listener) {
      final sub = ctl.stream.listen(listener.add, onError: listener.addError);
      () async {
        // The history lives on this phone, so it shows at once, with or without internet.
        try {
          listener.add(await _vault.load(_me, peerId));
        } catch (_) {}
        try {
          await _ready();
          listener.add(await _vault.load(_me, peerId));
          await _drain();
          unawaited(_syncReceipts(peerId));
        } catch (e) {
          if (!_isOffline(e)) listener.addError(_map(e));
        }
      }();
      listener.onCancel = sub.cancel;
    });
  }

  Future<void> _sendPayload(String peerId, SecurePayload payload) => _guard(() async {
    await _ready();
    final envelopes = await _engine.encryptFor(peerId, payload.encode());
    final id = await _db.rpc(
      'send_message',
      params: {
        'p_receiver': peerId,
        'p_client_msg_id': payload.clientId,
        'p_sender_device': _engine.deviceId,
        'p_envelopes': envelopes.map((e) => e.toJson()).toList(),
      },
    ) as String;
    final me = _me;
    await _vault.markSeen(me, me, payload.clientId);
    final list = await _vault.upsert(
      me,
      peerId,
      ChatMessage(
        id: id,
        senderId: me,
        receiverId: peerId,
        content: payload.text,
        voice: payload.voice,
        image: payload.image,
        isRead: false,
        createdAt: payload.sentAt,
        replyTo: payload.reply,
        viewOnce: payload.image?.once ?? false,
      ),
    );
    _threads[peerId]?.add(list);
    _social.add(null);
  });

  Future<void> _sendControl(String peerId, SecurePayload payload, int kind) => _guard(() async {
    await _ready();
    final envelopes = await _engine.encryptFor(peerId, payload.encode());
    await _db.rpc(
      'send_message_control',
      params: {
        'p_receiver': peerId,
        'p_client_msg_id': payload.clientId,
        'p_sender_device': _engine.deviceId,
        'p_envelopes': envelopes.map((e) => e.toJson()).toList(),
        'p_kind': kind,
      },
    );
    await _vault.markSeen(_me, _me, payload.clientId);
  });

  Future<ChatMessage> _mine(String peerId, String messageId) async {
    final me = _me;
    final m = (await _vault.load(me, peerId)).where((x) => x.id == messageId && x.senderId == me && !x.deleted).firstOrNull;
    if (m == null) throw const AppException(AppErrorCode.invalidInput, 'That message can’t be changed.');
    return m;
  }

  @override
  Future<void> editMessage(String peerId, String messageId, String text) async {
    final t = text.trim();
    if (t.isEmpty) throw const AppException(AppErrorCode.invalidInput, 'Write something first.');
    final m = await _mine(peerId, messageId);
    if (m.content == null || m.isVoice || m.isImage) {
      throw const AppException(AppErrorCode.invalidInput, 'Only text messages can be edited.');
    }
    await _sendControl(peerId, SecurePayload(clientId: _uuid.v4(), sentAt: DateTime.now(), editTarget: messageId, text: t), 1);
    final list = await _vault.update(_me, peerId, (x) => x.id == messageId ? x.withEditedText(t) : x);
    _threads[peerId]?.add(list);
    _social.add(null);
  }

  @override
  Future<void> deleteMessage(String peerId, String messageId) async {
    final m = await _mine(peerId, messageId);
    if (!m.canDeleteForEveryone(_me, DateTime.now())) {
      throw const AppException(AppErrorCode.invalidInput, 'Messages can be deleted for everyone only within 7 days.');
    }
    await _sendControl(peerId, SecurePayload(clientId: _uuid.v4(), sentAt: DateTime.now(), deleteTarget: messageId), 2);
    final list = await _vault.update(_me, peerId, (x) => x.id == messageId ? x.asDeleted() : x);
    _threads[peerId]?.add(list);
    _social.add(null);
    // Housekeeping: the encrypted file of a deleted voice note or photo is no longer needed.
    try {
      if (m.voice != null) await _db.storage.from('voice_notes').remove([m.voice!.path]);
      if (m.image != null) await _db.storage.from('chat_images').remove([m.image!.path]);
    } catch (_) {}
  }

  @override
  Future<void> deleteMessagesForMe(String peerId, List<String> messageIds) async {
    final list = await _vault.remove(_me, peerId, messageIds.toSet());
    _threads[peerId]?.add(list);
    _social.add(null);
  }

  @override
  Future<void> deleteMessagesForEveryone(String peerId, List<String> messageIds) async {
    // Check everything first so a mixed pick never half-deletes.
    final mine = await _vault.load(_me, peerId);
    final now = DateTime.now();
    for (final id in messageIds) {
      final m = mine.where((x) => x.id == id).firstOrNull;
      if (m == null || !m.canDeleteForEveryone(_me, now)) {
        throw const AppException(
          AppErrorCode.invalidInput,
          'Only your own messages sent in the last 7 days can be deleted for everyone.',
        );
      }
    }
    for (final id in messageIds) {
      await deleteMessage(peerId, id);
    }
  }

  @override
  Future<void> touchPresence() async {
    try {
      await _db.rpc('presence_ping');
    } catch (_) {
      try {
        await _db.rpc('touch_presence');
      } catch (_) {}
    }
  }

  @override
  Stream<PeerPresence?> watchPeerPresence(String peerId) {
    late StreamController<PeerPresence?> out;
    RealtimeChannel? ch;
    PeerPresence? fromRow(Map<String, dynamic> r) {
      final at = r['last_active_at'];
      if (at is! String) return null;
      final last = DateTime.parse(at).toLocal();
      final off = r['offline_at'] is String ? DateTime.parse(r['offline_at'] as String).toLocal() : null;
      // A fresh change from the server means they were just active; expiry is checked by the server on the next refresh
      // (comparing with this phone's clock would hide "online" whenever the clock is a little off).
      final online = off == null || last.isAfter(off);
      return PeerPresence(last, online);
    }

    out = StreamController<PeerPresence?>(
      onListen: () async {
        out.add(await peerPresence(peerId));
        try {
          ch = _db.channel('presence:$peerId:${_uuid.v4()}');
          ch!
              .onPostgresChanges(
                event: PostgresChangeEvent.all,
                schema: 'public',
                table: 'user_presence',
                filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: peerId),
                callback: (p) {
                  final row = p.newRecord;
                  if (row.isNotEmpty && !out.isClosed) out.add(fromRow(row));
                },
              )
              .subscribe();
        } catch (_) {} // the periodic refresh in the chat still keeps it right
      },
      onCancel: () async {
        final c = ch;
        if (c != null) await _db.removeChannel(c);
      },
    );
    return out.stream;
  }

  @override
  Future<FunLines> funLines() async {
    try {
      return FunLines.fromRows(await _db.rpc('fun_lines_list') as List);
    } catch (_) {
      return FunLines.defaults;
    }
  }

  @override
  Future<int> callUnlockDays() async {
    try {
      return (await _db.rpc('call_unlock_days') as num?)?.toInt() ?? 4;
    } catch (_) {
      return 4;
    }
  }

  @override
  Future<void> startDemoCall(String peerId) => _guard(() async {
    await _db.rpc('start_demo_call', params: {'p_peer': peerId});
  });

  @override
  bool get liveCalls => true;

  @override
  Future<String> callStart(String peerId) => _guard(() async {
    final id = await _db.rpc('call_start', params: {'p_peer': peerId});
    return id as String;
  });

  @override
  Future<String> callRespond(String callId, bool accept) => _guard(() async {
    return await _db.rpc('call_respond', params: {'p_call': callId, 'p_accept': accept}) as String;
  });

  @override
  Future<String> callEnd(String callId) => _guard(() async {
    return await _db.rpc('call_end', params: {'p_call': callId}) as String;
  });

  VoiceCall? _callRow(Object? rows) {
    final list = rows as List?;
    if (list == null || list.isEmpty) return null;
    final r = Map<String, dynamic>.from(list.first as Map);
    return VoiceCall(
      id: r['id'] as String,
      callerId: r['caller_id'] as String,
      callerName: (r['caller_name'] as String?) ?? '',
      state: (r['state'] as String?) ?? 'ringing',
    );
  }

  @override
  Future<VoiceCall?> callGet(String callId) =>
      _guard(() async => _callRow(await _db.rpc('call_get', params: {'p_call': callId})));

  @override
  Future<VoiceCall?> callIncoming() async {
    try {
      final row = _callRow(await _db.rpc('call_incoming'));
      return row == null ? null : VoiceCall(id: row.id, callerId: row.callerId, callerName: row.callerName, state: 'ringing');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<CallCredentials> callCredentials(String callId) => _guard(() async {
    try {
      final res = await _db.functions.invoke('call-token', body: {'call_id': callId});
      final d = Map<String, dynamic>.from(res.data as Map);
      return CallCredentials(
        appId: (d['app_id'] as num).toInt(),
        userId: d['user_id'] as String,
        roomId: d['room_id'] as String,
        token: d['token'] as String,
      );
    } on FunctionException catch (e) {
      if (e.status == 503) throw const AppException(AppErrorCode.unknown, 'Calling isn’t switched on yet.');
      throw const AppException(AppErrorCode.unknown, 'Couldn’t connect the call. Try again.');
    }
  });

  @override
  Future<void> presenceOffline() async {
    // Sent at once when the app goes to the background; one quick retry if the first try hits a hiccup.
    for (var i = 0; i < 2; i++) {
      try {
        await _db.rpc('presence_offline');
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
  }

  @override
  Future<PeerPresence?> peerPresence(String peerId) async {
    try {
      final r = await _db.rpc('peer_presence_v2', params: {'p_peer': peerId});
      final rows = r is List ? r : (r == null ? const [] : [r]);
      if (rows.isEmpty) return null;
      final m = (rows.first as Map).cast<String, dynamic>();
      return PeerPresence(DateTime.parse(m['last_active_at'] as String).toLocal(), m['online'] as bool? ?? false);
    } catch (_) {
      // Older server: the 2-minute rule on the last active time.
      final t = await peerLastActive(peerId);
      return t == null ? null : PeerPresence(t, DateTime.now().difference(t).inSeconds < 120);
    }
  }

  @override
  Future<DateTime?> peerLastActive(String peerId) async {
    try {
      final r = await _db.rpc('peer_presence', params: {'p_peer': peerId});
      return r == null ? null : DateTime.parse(r as String).toLocal();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> sendText(String peerId, String text, {ReplyRef? replyTo}) async {
    final payload = SecurePayload(clientId: _uuid.v4(), sentAt: DateTime.now(), text: text, reply: replyTo);
    try {
      await _sendPayload(peerId, payload);
    } catch (e) {
      // No internet: keep the message on this phone (with a clock) and send it when the connection is back.
      if (!_isOffline(e)) rethrow;
      await _queueText(peerId, payload);
    }
  }

  /// Reads from the server and keeps a copy on this phone; with no internet the last copy is used instead, so Chats and
  /// You still open. Nothing is shown from the copy while the server answers.
  Future<List<dynamic>> _cachedRows(String key, Future<List<dynamic>> Function() fetch) async {
    String? raw;
    try {
      raw = await _kv.read('cache:$key');
    } catch (_) {}
    // Already known to be offline a moment ago: show the saved copy straight away instead of waiting for another failure.
    if (raw != null && DateTime.now().isBefore(_offlineUntil)) return jsonDecode(raw) as List;
    try {
      final rows = await fetch().timeout(Duration(seconds: raw != null ? 3 : 8));
      try {
        await _kv.write('cache:$key', jsonEncode(rows));
      } catch (_) {}
      return rows;
    } catch (e) {
      if (_isOffline(e)) {
        _offlineUntil = DateTime.now().add(const Duration(seconds: 20));
        if (raw != null) return jsonDecode(raw) as List;
      }
      rethrow;
    }
  }

  DateTime _offlineUntil = DateTime.fromMillisecondsSinceEpoch(0);

  static bool _isOffline(Object e) {
    if (e is TimeoutException || e is AuthRetryableFetchException) return true;
    final m = e is AppException ? e : _map(e);
    return m is AppException && m.code == AppErrorCode.network;
  }

  String get _outboxKey => 'outbox:$_me';
  Timer? _outboxTimer;

  void _startOutboxTimer() {
    _outboxTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      if (currentUserId != null) unawaited(_flushOutbox());
    });
  }

  Future<List<Map<String, dynamic>>> _readOutbox() async {
    final raw = await _kv.read(_outboxKey);
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  Future<void> _queueText(String peerId, SecurePayload p) async {
    final me = _me;
    final box = await _readOutbox();
    box.add({
      'peer': peerId,
      'id': p.clientId,
      'text': p.text,
      'at': p.sentAt.toUtc().toIso8601String(),
      if (p.reply != null) 'rp': p.reply!.toJson(),
    });
    await _kv.write(_outboxKey, jsonEncode(box));
    final list = await _vault.upsert(
      me,
      peerId,
      ChatMessage(
        id: 'pending:${p.clientId}',
        senderId: me,
        receiverId: peerId,
        content: p.text,
        isRead: false,
        createdAt: p.sentAt,
        replyTo: p.reply,
        pending: true,
      ),
    );
    _threads[peerId]?.add(list);
    _social.add(null);
    _startOutboxTimer();
  }

  bool _flushing = false;

  /// Sends the messages written without internet, oldest first. Stops at the first one that still cannot go.
  Future<void> _flushOutbox() async {
    if (_flushing || currentUserId == null) return;
    _flushing = true;
    try {
      final me = _me;
      var box = await _readOutbox();
      while (box.isNotEmpty) {
        final e = box.first;
        final peer = e['peer'] as String;
        final id = e['id'] as String;
        try {
          await _sendPayload(
            peer,
            SecurePayload(
              clientId: id,
              sentAt: DateTime.parse(e['at'] as String).toLocal(),
              text: e['text'] as String?,
              reply: e['rp'] == null ? null : ReplyRef.fromJson((e['rp'] as Map).cast<String, dynamic>()),
            ),
          );
        } catch (err) {
          final m = err is AppException ? err : _map(err);
          final keep = m is AppException && (m.code == AppErrorCode.network || m.code == AppErrorCode.rateLimited);
          if (keep) break;
          // Cannot be sent at all (for example the person blocked you): drop the unsent copy.
        }
        final list = await _vault.remove(me, peer, {'pending:$id'});
        _threads[peer]?.add(list);
        box = (await _readOutbox()).where((x) => x['id'] != id).toList();
        await _kv.write(_outboxKey, jsonEncode(box));
        _social.add(null);
      }
    } catch (_) {
      /* try again on the next tick */
    } finally {
      _flushing = false;
    }
  }

  @override
  Future<void> sendVoice(String peerId, Uint8List aacBytes, {String? localPath, Duration duration = Duration.zero}) =>
      _guard(() async {
        final me = _me;
        final clientId = _uuid.v4();
        final path = '${_pairKey(me, peerId)}/$clientId.bin';
        final sealed = await E2eeEngine.sealAttachment(aacBytes, 'voice:$path');
        await _db.storage
            .from('voice_notes')
            .uploadBinary(path, sealed.ciphertext, fileOptions: const FileOptions(contentType: 'application/octet-stream'));
        await _sendPayload(
          peerId,
          SecurePayload(
            clientId: clientId,
            sentAt: DateTime.now(),
            voice: VoiceRef(
              path: path,
              key: sealed.key,
              nonce: sealed.nonce,
              sha256: sealed.sha256,
              millis: duration.inMilliseconds,
            ),
          ),
        );
      });

  final _voiceCache = <String, Uint8List>{};

  /// Decrypted voice notes are kept in memory for this run, and the sealed (still encrypted) file is kept in this phone's
  /// private cache, so a voice note that was played once is never downloaded again (also works offline).
  @override
  Future<VoicePlayback> voicePlayback(ChatMessage message) => _guard(() async {
    final v = message.voice!;
    final hit = _voiceCache[v.path];
    if (hit != null) return VoicePlayback.bytes(hit);

    Future<Uint8List> open(Uint8List ciphertext) =>
        E2eeEngine.openAttachment(key: v.key, nonce: v.nonce, ciphertext: ciphertext, sha256: v.sha256, aad: 'voice:${v.path}');

    File? file;
    Uint8List? bytes;
    try {
      file = await _sealedFile('voice/${v.path}');
      if (file.existsSync()) {
        final saved = await file.readAsBytes();
        if (saved.isNotEmpty) {
          try {
            bytes = await open(saved);
          } catch (_) {
            // A half-written or damaged saved copy (the app was closed while saving, a bad connection): throw it away
            // and fetch the note again instead of failing on it every time.
            try {
              file.deleteSync();
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      file = null;
    }

    if (bytes == null) {
      // Weak connections drop downloads now and then: try a few times before giving up.
      Object? last;
      for (var attempt = 0; attempt < 3 && bytes == null; attempt++) {
        if (attempt > 0) await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
        try {
          final ciphertext = await _db.storage.from('voice_notes').download(v.path);
          bytes = await open(ciphertext); // only a complete, verified download is kept
          try {
            // Written to a temporary file and renamed, so a half-written file can never be mistaken for the note.
            final tmp = File('${file?.path}.part');
            if (file != null) {
              await tmp.writeAsBytes(ciphertext, flush: true);
              await tmp.rename(file.path);
            }
          } catch (_) {
            /* disk full: it still plays */
          }
        } catch (e) {
          last = e;
        }
      }
      if (bytes == null) throw last ?? StateError('voice note unavailable');
    }

    if (_voiceCache.length > 40) _voiceCache.remove(_voiceCache.keys.first);
    _voiceCache[v.path] = bytes;
    return VoicePlayback.bytes(bytes);
  });

  @override
  Future<void> sendImage(
    String peerId,
    Uint8List webp, {
    required int width,
    required int height,
    bool once = false,
    String? caption,
  }) => _guard(() async {
    final me = _me;
    final clientId = _uuid.v4();
    final path = '${_pairKey(me, peerId)}/$clientId.bin';
    final sealed = await E2eeEngine.sealAttachment(webp, 'image:$path');
    await _db.storage
        .from('chat_images')
        .uploadBinary(path, sealed.ciphertext, fileOptions: const FileOptions(contentType: 'application/octet-stream'));
    await _sendPayload(
      peerId,
      SecurePayload(
        clientId: clientId,
        sentAt: DateTime.now(),
        text: caption,
        image: ImageRef(
          path: path,
          key: sealed.key,
          nonce: sealed.nonce,
          sha256: sealed.sha256,
          width: width,
          height: height,
          once: once,
        ),
      ),
    );
  });

  final _imageCache = <String, Uint8List>{};

  @override
  Uint8List? cachedImageBytes(ChatMessage message) {
    final path = message.image?.path;
    return path == null ? null : _imageCache[path];
  }

  /// The sealed (still encrypted) photo as the server holds it, kept in this phone's private cache so a photo opened
  /// once is never downloaded again. Only ciphertext is stored; the key stays in the encrypted message vault.
  Future<File> _sealedFile(String path) async {
    final base = await getApplicationCacheDirectory();
    final dir = Directory('${base.path}/vouby_chat/${_me.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/${path.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}');
  }

  @override
  Future<void> markPhotoViewed(String peerId, String messageId) async {
    final me = _me;
    final target = (await _vault.load(me, peerId)).where((m) => m.id == messageId).firstOrNull;
    final path = target?.image?.path;
    if (path != null) _imageCache.remove(path);
    final list = await _vault.update(me, peerId, (m) => m.id == messageId && m.senderId != me ? m.asViewed() : m);
    _threads[peerId]?.add(list);
    _social.add(null);
    await markListened(messageId); // the sender sees "Opened"
  }

  @override
  Future<Uint8List> imageBytes(ChatMessage message) => _guard(() async {
    final img = message.image!;
    final cached = _imageCache[img.path];
    if (cached != null) return cached;
    Uint8List? ciphertext;
    File? file;
    try {
      file = await _sealedFile(img.path);
      if (file.existsSync()) ciphertext = await file.readAsBytes();
    } catch (_) {
      file = null;
    }
    if (ciphertext == null || ciphertext.isEmpty) {
      ciphertext = await _db.storage.from('chat_images').download(img.path);
      try {
        await file?.writeAsBytes(ciphertext, flush: true);
      } catch (_) {
        /* disk full: the photo still shows */
      }
    }
    final bytes = await E2eeEngine.openAttachment(
      key: img.key,
      nonce: img.nonce,
      ciphertext: ciphertext,
      sha256: img.sha256,
      aad: 'image:${img.path}',
    );
    if (_imageCache.length > 150) _imageCache.remove(_imageCache.keys.first);
    return _imageCache[img.path] = bytes;
  });

  @override
  Future<void> markThreadRead(String peerId) async {
    final me = _me;
    // The unread count lives on this phone, so it is cleared first and always; telling the server (for the
    // sender's double tick) is best effort and can't leave the count stuck.
    final list = await _vault.update(me, peerId, (m) => m.receiverId == me && !m.isRead ? m.copyWith(isRead: true) : m);
    _threads[peerId]?.add(list);
    _social.add(null);
    try {
      await _db.from('messages').update({'is_read': true}).eq('receiver_id', me).eq('sender_id', peerId).eq('is_read', false);
    } catch (_) {}
  }

  @override
  Future<String?> safetyNumber(String peerId) => _guard(() async {
    await _ready();
    return _engine.safetyNumber(peerId);
  });

  // -------------------------------------------------------------- safety ----

  @override
  Future<void> unmatch(String peerId) => _guard(() async {
    await _db.rpc('unmatch', params: {'p_peer': peerId});
    await _vault.deleteThread(_me, peerId);
    _social.add(null);
  });

  @override
  Future<void> blockUser(String peerId) => _guard(() async {
    await _db.rpc('block_user', params: {'p_peer': peerId});
    await _vault.deleteThread(_me, peerId);
    _social.add(null);
  });

  @override
  Future<List<BlockedUser>> blockedUsers() => _guard(() async {
    final rows = (await _db.rpc('my_blocked_users') as List).cast<Map<String, dynamic>>();
    return [
      for (final r in rows)
        BlockedUser(
          id: r['user_id'] as String,
          fullName: r['full_name'] as String,
          city: (r['city'] as String?) ?? '',
          blockedAt: DateTime.parse(r['blocked_at'] as String).toLocal(),
        ),
    ];
  });

  @override
  Future<void> unblock(String peerId) => _guard(() async {
    await _db.rpc('unblock_user', params: {'p_peer': peerId});
    _social.add(null);
  });

  @override
  Future<void> report(
    String peerId,
    ReportReason reason, {
    String? details,
    List<ChatMessage> evidence = const [],
    bool block = true,
  }) => _guard(() async {
    await _db.rpc(
      'submit_report',
      params: {
        'p_reported': peerId,
        'p_reason': reason.wire,
        'p_details': details,
        'p_evidence': evidence.isEmpty
            ? null
            : [
                for (final m in evidence.take(20))
                  {
                    'message_id': m.id,
                    'from_reported_user': m.senderId == peerId,
                    'sent_at': m.createdAt.toUtc().toIso8601String(),
                    'text': m.isVoice ? '[voice note — not shared]' : m.content,
                  },
              ],
        'p_block': block,
      },
    );
    if (block) await _vault.deleteThread(_me, peerId);
    _social.add(null);
  });

  @override
  Future<String> reportWithEvidence(
    String peerId,
    ReportReason reason, {
    String? details,
    String? contentRef,
    ReportEvidence evidence = const ReportEvidence(),
    bool block = true,
  }) => _guard(() async {
    final rows = await _db.rpc(
      'submit_report_v2',
      params: {
        'p_reported': peerId,
        'p_reason': reason.wire,
        'p_details': details,
        'p_content_ref': contentRef,
        'p_evidence': evidence.texts.isEmpty ? null : evidence.texts.take(20).toList(),
        'p_block': block,
      },
    ) as List;
    final r = (rows.first as Map).cast<String, dynamic>();
    final reportId = r['id'] as String;
    // Photos the reporter selected, decrypted on this device, sent with consent.
    for (final (i, (messageId, bytes)) in evidence.images.take(10).indexed) {
      final data = Uint8List.fromList(bytes);
      final webp = data.length > 12 && String.fromCharCodes(data.sublist(8, 12)) == 'WEBP';
      final path = '$reportId/$i.${webp ? 'webp' : 'jpg'}';
      await _db.storage
          .from('report_evidence')
          .uploadBinary(path, data, fileOptions: FileOptions(contentType: webp ? 'image/webp' : 'image/jpeg'));
      await _db.rpc(
        'add_report_evidence',
        params: {'p_report': reportId, 'p_kind': 'image', 'p_message_ref': messageId, 'p_path': path},
      );
    }
    if (block) await _vault.deleteThread(_me, peerId);
    _social.add(null);
    return r['report_no'] as String;
  });

  // ---------------------------------------------------- account security ----

  String? get _sessionId {
    final token = _db.auth.currentSession?.accessToken;
    if (token == null) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1])))) as Map;
      return payload['session_id'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<SessionInfo>> sessions() => _guard(() async {
    final rows = (await _db.rpc('my_sessions') as List).cast<Map<String, dynamic>>();
    final current = _sessionId;
    return [
      for (final r in rows)
        SessionInfo(
          id: r['id'] as String,
          createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
          lastActive: r['updated_at'] == null ? null : DateTime.parse(r['updated_at'] as String).toLocal(),
          userAgent: r['user_agent'] as String?,
          aal: r['aal'] as String?,
          isCurrent: r['id'] == current,
        ),
    ];
  });

  @override
  Future<void> revokeSession(String sessionId) => _guard(() => _db.rpc('revoke_session', params: {'p_session': sessionId}));

  @override
  Future<void> signOutOtherSessions() => _guard(() => _db.auth.signOut(scope: SignOutScope.others));

  @override
  Future<List<VoubyBroadcastRow>> voubyBroadcasts({DateTime? since}) => _guard(() async {
    await _ready();
    final rows = await _db.rpc('my_vouby_broadcasts', params: {'p_since': since?.toUtc().toIso8601String()}) as List;
    final list = [for (final r in rows) VoubyBroadcastRow.fromJson((r as Map).cast<String, dynamic>())];
    list.sort((a, b) => a.deliveredAt.compareTo(b.deliveredAt));
    return list;
  });

  @override
  Future<void> markVoubyBroadcast(String id, {required bool click}) async {
    try {
      await _ready();
      await _db.rpc('vouby_broadcast_mark', params: {'p_id': id, 'p_what': click ? 'click' : 'open'});
    } catch (_) {}
  }

  @override
  Future<String?> voubyBroadcastImageUrl(String path) async {
    try {
      await _ready();
      return await _db.storage.from('vouby_broadcasts').createSignedUrl(path, 3600);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<DeviceInfo>> devices() => _guard(() async {
    await _ready();
    final rows = await _db
        .from('devices')
        .select('id, label, platform, created_at, last_seen_at')
        .eq('user_id', _me)
        .isFilter('revoked_at', null)
        .order('created_at');
    return [
      for (final r in rows)
        DeviceInfo(
          id: r['id'] as String,
          label: r['label'] as String,
          platform: r['platform'] as String,
          createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
          lastSeen: DateTime.parse(r['last_seen_at'] as String).toLocal(),
          isThisDevice: r['id'] == _engine.deviceId,
        ),
    ];
  });

  @override
  Future<void> revokeDevice(String deviceId) => _guard(() => _db.rpc('revoke_device', params: {'p_device': deviceId}));

  @override
  Future<MfaState> mfaState() => _guard(() async {
    final factors = await _db.auth.mfa.listFactors();
    final aal = _db.auth.mfa.getAuthenticatorAssuranceLevel();
    final verified = factors.totp.where((f) => f.status == FactorStatus.verified).map((f) => f.id).toList();
    final isAal2 = aal.currentLevel == AuthenticatorAssuranceLevels.aal2;
    return MfaState(verifiedFactorIds: verified, sessionIsAal2: isAal2, needsChallenge: verified.isNotEmpty && !isAal2);
  });

  @override
  Future<TotpEnrollment> enrollTotp() => _guard(() async {
    // Drop abandoned, never-verified factors first.
    final factors = await _db.auth.mfa.listFactors();
    for (final f in factors.all.where((f) => f.status == FactorStatus.unverified)) {
      await _db.auth.mfa.unenroll(f.id);
    }
    final r = await _db.auth.mfa.enroll(factorType: FactorType.totp, issuer: 'Vouby', friendlyName: 'Authenticator app');
    return TotpEnrollment(factorId: r.id, secret: r.totp!.secret, uri: r.totp!.uri);
  });

  @override
  Future<void> verifyTotp(String factorId, String code) => _guard(() async {
    await _db.auth.mfa.challengeAndVerify(factorId: factorId, code: code);
  });

  @override
  Future<void> removeTotp(String factorId) => _guard(() async {
    await _db.auth.mfa.unenroll(factorId);
  });

  @override
  Future<void> deleteAccount({String? reason, String? details}) => _guard(() async {
    try {
      await _db.functions.invoke('delete-account', body: {'reason': ?reason, 'details': ?details});
    } on FunctionException catch (e) {
      throw AppException(
        e.status == 403 ? AppErrorCode.mfaRequired : AppErrorCode.unknown,
        e.status == 403 ? 'Verify with your authenticator app first.' : 'Account deletion failed. Try again.',
      );
    }
    await _stopInbox();
    await MediaDiskCache.instance.clear(_db.auth.currentUser?.id);
    await _engine.wipe();
    await _kv.deleteAll();
    await _db.auth.signOut(scope: SignOutScope.local);
  });

  // ---------------------------------------------------------------- staff ----

  // ------------------------------------------------------------- helpers ----

  static String _pairKey(String a, String b) => (a.compareTo(b) < 0) ? '${a}_$b' : '${b}_$a';

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } catch (e) {
      throw _map(e);
    }
  }

  /// Maps server errors to user-facing messages without leaking internals.
  static Object _map(Object e) {
    if (e is AppException) return e;
    if (e is E2eeException) return AppException(AppErrorCode.encryption, e.message);
    if (e is PostgrestException) {
      final hint = e.hint ?? '';
      return switch (hint) {
        'SUBSCRIPTION_REQUIRED' => AppException(
          AppErrorCode.subscriptionRequired,
          e.message.replaceAll('Fast-Track', 'Vouby Peek'),
        ),
        'PLAN_REQUIRED' => AppException(AppErrorCode.planRequired, e.message),
        'SWIPE_LIMIT' => const AppException(AppErrorCode.limitReached, 'You’re out of swipes for today. They reset at midnight.'),
        'REWIND_LIMIT' => const AppException(AppErrorCode.limitReached, 'No rewinds left this month.'),
        'NOTE_LIMIT' => const AppException(AppErrorCode.limitReached, 'No intro notes left this week.'),
        'SPOTLIGHT_LIMIT' => const AppException(AppErrorCode.limitReached, 'No Spotlights left this month.'),
        'SPOTLIGHT_ACTIVE' => const AppException(AppErrorCode.limitReached, 'You already have a Spotlight running.'),
        'DISTRICT_NOT_LIVE' => const AppException(AppErrorCode.limitReached, 'Spotlight isn’t open in that district yet.'),
        'RATE_LIMIT' => const AppException(AppErrorCode.rateLimited, 'You’re doing that too fast. Try again in a minute.'),
        'MFA_REQUIRED' => const AppException(AppErrorCode.mfaRequired, 'Verify with your authenticator app to continue.'),
        'DEVICE_LIMIT' => const AppException(
          AppErrorCode.deviceLimit,
          'You’re signed in on 5 devices. Remove one in Security settings.',
        ),
        'UNDER_18' => const AppException(AppErrorCode.underage, 'Vouby is only for people aged 18 and over.'),
        'DOB_LOCKED' => const AppException(AppErrorCode.dobLocked, 'Your date of birth can’t be changed.'),
        'DOB_REQUIRED' => const AppException(AppErrorCode.dobRequired, 'Add your date of birth first.'),
        'VERIFICATION_PENDING' => const AppException(AppErrorCode.verificationPending, 'Your verification is being reviewed.'),
        'CONTACT_INFO' => const AppException(AppErrorCode.contactInfo, 'Phone numbers, @handles and links are not allowed.'),
        'ONBOARDING_INCOMPLETE' => AppException(AppErrorCode.onboardingIncomplete, e.message),
        'PHOTO_SLOTS_FULL' => const AppException(AppErrorCode.photoSlotsFull, 'All 6 photo slots are full.'),
        'PHOTO_MINIMUM' => const AppException(
          AppErrorCode.photoMinimum,
          'Profiles need 4 photos. Replace this photo instead of removing it.',
        ),
        'ACCOUNT_RESTRICTED' => AppException(AppErrorCode.accountRestricted, e.message),
        _ when e.code == '22023' => AppException(AppErrorCode.invalidInput, e.message),
        _ =>
          e.code == '23514' && e.message.contains('tags_valid')
              ? const AppException(
                  AppErrorCode.invalidInput,
                  'One of your interests or languages has a character we can’t save. Pick a different one.',
                )
              : e.code == '23514' && e.message.contains('clean')
              ? const AppException(AppErrorCode.contactInfo, 'Phone numbers, @handles and links are not allowed.')
              : e.code == '42501'
              ? const AppException(AppErrorCode.notConnected, 'You can’t do that with this person.')
              : const AppException(AppErrorCode.unknown, 'Something went wrong. Try again.'),
      };
    }
    if (e is AuthException) {
      return switch (e.code) {
        'otp_disabled' || 'signup_disabled' || 'user_not_found' => const AppException(
          AppErrorCode.unknown,
          'No account uses this email. New accounts sign up with a mobile number.',
        ),
        'email_exists' => const AppException(AppErrorCode.unknown, 'This email is already used by another account.'),
        'otp_expired' => const AppException(AppErrorCode.unknown, 'That code is wrong or has expired. Try again.'),
        'sms_send_failed' ||
        'phone_provider_disabled' => const AppException(AppErrorCode.unknown, 'Couldn’t send the code. Try again in a minute.'),
        'over_sms_send_rate_limit' || 'over_request_rate_limit' => const AppException(
          AppErrorCode.rateLimited,
          'Too many codes requested. Wait a minute and try again.',
        ),
        _ => AppException(AppErrorCode.unknown, e.message),
      };
    }
    if (e is StorageException) return const AppException(AppErrorCode.unknown, 'Upload failed. Try again.');
    return const AppException(AppErrorCode.network, 'Something went wrong. Check your connection.');
  }
}
