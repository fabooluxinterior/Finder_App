import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/chat_backup.dart';
import '../../providers.dart';
import '../notices/vouby_notices.dart';
import '../../security/chat_backup.dart';
import '../../security/message_vault.dart';

/// Where the backup key can also live (Google's Block Store on Android). Tests override it.
final cloudKeyStoreProvider = Provider<CloudKeyStore>((ref) => BlockStoreKeyStore());

final chatBackupCryptoProvider = Provider<ChatBackupCrypto>(
  (ref) => ChatBackupCrypto(kv: ref.watch(secureKvProvider), cloud: ref.watch(cloudKeyStoreProvider)),
);

class ChatBackupState {
  const ChatBackupState({
    this.loaded = false,
    this.enabled = true,
    this.busy = false,
    this.restoring = false,
    this.info,
    this.offer,
    this.message,
    this.keyMissing = false,
    this.hasPin = false,
    this.needPin = false,
    this.suggestPin = false,
  });

  final bool loaded;
  final bool enabled;
  final bool busy;
  final bool restoring;

  /// The backup on the server (null: none yet).
  final ChatBackupInfo? info;

  /// A backup that is on the server while this phone has fewer chats than it: the person is asked whether to restore it.
  final ChatBackupInfo? offer;
  final String? message;

  /// A backup exists but this phone has no key for it (no Google copy of the key).
  final bool keyMissing;

  /// A recovery PIN is set on this phone.
  final bool hasPin;

  /// The backup on the server is locked with a PIN and this phone has no key: the PIN is needed to restore it.
  final bool needPin;

  /// Show the one-time "protect your backup with a PIN" question.
  final bool suggestPin;

  ChatBackupState copyWith({
    bool? loaded,
    bool? enabled,
    bool? busy,
    bool? restoring,
    ChatBackupInfo? info,
    Object? offer = _keep,
    Object? message = _keep,
    bool? keyMissing,
    bool? hasPin,
    bool? needPin,
    bool? suggestPin,
  }) => ChatBackupState(
    loaded: loaded ?? this.loaded,
    enabled: enabled ?? this.enabled,
    busy: busy ?? this.busy,
    restoring: restoring ?? this.restoring,
    info: info ?? this.info,
    offer: identical(offer, _keep) ? this.offer : offer as ChatBackupInfo?,
    message: identical(message, _keep) ? this.message : message as String?,
    keyMissing: keyMissing ?? this.keyMissing,
    hasPin: hasPin ?? this.hasPin,
    needPin: needPin ?? this.needPin,
    suggestPin: suggestPin ?? this.suggestPin,
  );

  static const _keep = Object();
}

/// Saves the chat history (locked on the phone) to the server in the background, and offers to put it back after a reinstall.
///
/// Safety rules: a backup is never replaced by a smaller one made on a fresh phone before the person has chosen to restore or to
/// start fresh, and restoring never removes anything that is already on the phone.
final chatBackupProvider = NotifierProvider<ChatBackupController, ChatBackupState>(ChatBackupController.new);

class ChatBackupController extends Notifier<ChatBackupState> {
  Timer? _timer;
  Timer? _debounce;
  bool _started = false;
  bool _declined = false; // "Not now" this session: do not ask again until the app restarts

  @override
  ChatBackupState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _debounce?.cancel();
      MessageVault.changes.removeListener(_onVaultChanged);
    });
    return const ChatBackupState();
  }

  String? get _uid => ref.read(backendProvider).currentUserId;
  String _onKey(String uid) => 'chat_backup_on:$uid';
  String _doneKey(String uid) => 'chat_backup_resolved:$uid';
  String _pinAskedKey(String uid) => 'chat_backup_pin_asked:$uid';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  /// Called once when the signed-in app opens.
  Future<void> start() async {
    if (_started) return;
    final uid = _uid;
    if (uid == null) return;
    _started = true;
    final prefs = await _prefs();
    final enabled = prefs?.getBool(_onKey(uid)) ?? true;
    ChatBackupInfo? info;
    try {
      info = await ref.read(backendProvider).chatBackupInfo();
    } catch (_) {}
    final pin = await ref.read(chatBackupCryptoProvider).hasPin(uid);
    if (ref.mounted) state = state.copyWith(loaded: true, enabled: enabled, info: info, hasPin: pin);
    await _checkRestore(uid, prefs, info);
    MessageVault.changes.addListener(_onVaultChanged);
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => backupIfChanged());
    // A first backup soon after opening when none exists yet or the last one is old.
    if (enabled && (info == null || DateTime.now().difference(info.updatedAt) > const Duration(hours: 20))) {
      unawaited(Future<void>.delayed(const Duration(seconds: 20), backupIfChanged));
    }
  }

  void _onVaultChanged() {
    if (!state.enabled) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(minutes: 3), backupIfChanged);
  }

  int _lastSeenChange = -1;

  /// Backs up when something changed since the last run (called by timers and when the app goes to the background).
  Future<void> backupIfChanged() async {
    if (!ref.mounted) return;
    if (!state.enabled || state.busy || state.offer != null) return;
    final now = MessageVault.changes.value;
    if (now == _lastSeenChange && state.info != null) return;
    final ok = await backupNow();
    if (ok) _lastSeenChange = now;
  }

  Future<void> _checkRestore(String uid, SharedPreferences? prefs, ChatBackupInfo? info) async {
    if (prefs?.getBool(_doneKey(uid)) ?? false) return;
    if (info == null) {
      await prefs?.setBool(_doneKey(uid), true);
      return;
    }
    try {
      final local = await ref.read(backendProvider).exportChatHistory();
      if (local.chats >= info.chats) {
        await prefs?.setBool(_doneKey(uid), true); // this phone already has everything the backup has
        return;
      }
    } catch (_) {
      return;
    }
    if (ref.mounted) state = state.copyWith(offer: info);
  }

  Future<bool> _resolved(String uid) async => (await _prefs())?.getBool(_doneKey(uid)) ?? false;

  /// Saves now. Returns true when a backup was made.
  Future<bool> backupNow({bool manual = false, bool replace = false}) async {
    if (!ref.mounted) return false;
    final uid = _uid;
    if (uid == null || state.busy) return false;
    final b = ref.read(backendProvider);
    if (ref.mounted) state = state.copyWith(busy: true, message: null);
    final firstBackup = state.info == null;
    try {
      final snap = await b.exportChatHistory();
      if (snap.chats == 0) {
        if (ref.mounted) state = state.copyWith(busy: false, message: manual ? 'No chats to back up yet.' : null);
        return false;
      }
      if (!replace && !await _resolved(uid)) {
        final remote = await b.chatBackupInfo();
        if (remote != null && remote.chats > snap.chats) {
          // Do not overwrite a bigger backup before the person chose what to do with it.
          if (ref.mounted) state = state.copyWith(busy: false, offer: _declined ? null : remote);
          return false;
        }
      }
      final locked = await ref.read(chatBackupCryptoProvider).seal(uid, snap.bytes).timeout(const Duration(seconds: 40));
      await b.uploadChatBackup(locked, chats: snap.chats).timeout(const Duration(seconds: 90));
      final info = await b.chatBackupInfo();
      await (await _prefs())?.setBool(_doneKey(uid), true);
      if (ref.mounted) {
        state = state.copyWith(busy: false, info: info, keyMissing: false, message: manual ? 'Backed up just now.' : null);
      }
      final asked = (await _prefs())?.getBool(_pinAskedKey(uid)) ?? false;
      if (ref.mounted && !state.hasPin && !asked) state = state.copyWith(suggestPin: true);
      if (ref.mounted && (manual || firstBackup)) {
        final kb = info == null ? '' : ' · ${(info.bytes / 1024).ceil()} KB';
        await ref
            .read(voubyProvider.notifier)
            .add(
              VoubyKind.backupSaved,
              'Backup saved',
              '${snap.chats} ${snap.chats == 1 ? 'chat' : 'chats'}$kb. ${state.hasPin ? 'Locked with your recovery PIN.' : 'Encrypted on this phone before it was uploaded.'}',
              popup: !manual,
            );
      }
      return true;
    } catch (e) {
      debugPrint('chat backup failed: $e');
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          message: manual ? 'Could not back up (${_why(e)}). Check your connection and try again.' : null,
        );
      }
      return false;
    }
  }

  String _why(Object e) {
    final t = '$e'.replaceAll(RegExp(r'\s+'), ' ');
    return t.length > 90 ? '${t.substring(0, 90)}…' : t;
  }

  Future<void> setEnabled(bool on) async {
    final uid = _uid;
    if (uid == null) return;
    await (await _prefs())?.setBool(_onKey(uid), on);
    if (ref.mounted) state = state.copyWith(enabled: on, message: null);
    if (on) await backupNow(manual: true);
  }

  int _wrong = 0;
  DateTime? _lockedUntil;

  /// Restores the chats from the backup. Returns the number of chats restored, or null when it could not be done: then
  /// [ChatBackupState.needPin] (a PIN is needed), [ChatBackupState.keyMissing] or [ChatBackupState.message] says why.
  Future<int?> restore({String? pin}) async {
    final uid = _uid;
    if (uid == null || state.restoring) return null;
    final until = _lockedUntil;
    if (pin != null && until != null && DateTime.now().isBefore(until)) {
      if (ref.mounted) state = state.copyWith(message: 'Too many tries. Wait a little and try again.');
      return null;
    }
    final b = ref.read(backendProvider);
    final crypto = ref.read(chatBackupCryptoProvider);
    if (ref.mounted) state = state.copyWith(restoring: true, message: null, keyMissing: false);
    try {
      final locked = await b.downloadChatBackup();
      if (locked == null) {
        if (ref.mounted) state = state.copyWith(restoring: false, message: 'The backup could not be found.');
        return null;
      }
      var plain = await crypto.open(uid, locked);
      if (plain == null && ChatBackupCrypto.hasPinHeader(locked)) {
        if (pin == null) {
          if (ref.mounted) state = state.copyWith(restoring: false, needPin: true);
          return null;
        }
        plain = await crypto.openWithPin(uid, locked, pin);
        if (plain == null) {
          _wrong++;
          if (_wrong >= 5) {
            _lockedUntil = DateTime.now().add(Duration(seconds: 30 * (_wrong - 4)));
          }
          if (ref.mounted) state = state.copyWith(restoring: false, needPin: true, message: 'Wrong PIN. Try again.');
          return null;
        }
      }
      if (plain == null) {
        if (ref.mounted) state = state.copyWith(restoring: false, keyMissing: true);
        return null;
      }
      _wrong = 0;
      final n = await b.importChatHistory(plain);
      await (await _prefs())?.setBool(_doneKey(uid), true);
      final has = await crypto.hasPin(uid);
      if (ref.mounted) state = state.copyWith(restoring: false, offer: null, needPin: false, hasPin: has, message: null);
      ref.invalidate(connectionsProvider);
      return n;
    } catch (e) {
      debugPrint('chat restore failed: $e');
      if (ref.mounted) {
        state = state.copyWith(restoring: false, message: 'Could not restore. Check your connection and try again.');
      }
      return null;
    }
  }

  /// Sets (or changes) the recovery PIN and saves a backup that carries it. False when the backup could not be saved.
  Future<bool> setPin(String pin) async {
    final uid = _uid;
    if (uid == null) return false;
    try {
      final had = state.hasPin;
      await ref.read(chatBackupCryptoProvider).setPin(uid, pin);
      if (ref.mounted) state = state.copyWith(hasPin: true, suggestPin: false);
      if (ref.mounted) {
        await ref
            .read(voubyProvider.notifier)
            .add(
              had ? VoubyKind.pinChanged : VoubyKind.pinOn,
              had ? 'Recovery PIN changed' : 'Recovery PIN is on',
              had
                  ? 'Your recovery PIN was changed on this phone. Vouby cannot see it.'
                  : 'You will need it after a reinstall. Vouby cannot see it.',
              popup: false,
            );
      }
      await (await _prefs())?.setBool(_pinAskedKey(uid), true);
      return await backupNow(manual: true, replace: true);
    } catch (e) {
      debugPrint('set pin failed: $e');
      return false;
    }
  }

  /// The one-time question was answered ("Later" or "Set PIN"): do not ask again.
  Future<void> pinAsked() async {
    final uid = _uid;
    if (uid != null) await (await _prefs())?.setBool(_pinAskedKey(uid), true);
    if (ref.mounted) state = state.copyWith(suggestPin: false);
  }

  /// "Start fresh": keep the old backup on the server until the next backup replaces it.
  Future<void> startFresh() async {
    final uid = _uid;
    if (uid != null) await (await _prefs())?.setBool(_doneKey(uid), true);
    if (ref.mounted) state = state.copyWith(offer: null, keyMissing: false, needPin: false);
  }

  /// "Not now": ask again next time the app opens.
  void dismissOffer() {
    _declined = true;
    if (ref.mounted) state = state.copyWith(offer: null);
  }
}
