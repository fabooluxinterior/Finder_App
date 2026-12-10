import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers.dart';
import '../chats/chat_archive.dart';

/// How long Vouby stays in the main list after you last looked at its notices.
const voubyAutoArchiveAfter = Duration(minutes: 3);

enum VoubyKind { welcome, backupSaved, pinOn, pinChanged, newDevice }

/// One card in the Vouby thread. Notices are written on this phone from things that really happened (a backup was
/// saved, the recovery PIN changed, another device signed in); nothing in them is secret.
@immutable
class VoubyNotice {
  const VoubyNotice({required this.id, required this.kind, required this.title, required this.body, required this.at});
  final int id;
  final VoubyKind kind;
  final String title;
  final String body;
  final DateTime at;

  Map<String, dynamic> toJson() => {'id': id, 'k': kind.name, 't': title, 'b': body, 'a': at.millisecondsSinceEpoch};

  static VoubyNotice? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final kind = VoubyKind.values.where((k) => k.name == j['k']).firstOrNull;
      if (kind == null) return null;
      return VoubyNotice(
        id: (j['id'] as num).toInt(),
        kind: kind,
        title: '${j['t']}',
        body: '${j['b']}',
        at: DateTime.fromMillisecondsSinceEpoch((j['a'] as num).toInt()),
      );
    } catch (_) {
      return null;
    }
  }
}

@immutable
class VoubyState {
  const VoubyState({this.loaded = false, this.notices = const [], this.seenAt, this.threadOpen = false});
  final bool loaded;

  /// Oldest first.
  final List<VoubyNotice> notices;

  /// When the thread was last looked at (null = never).
  final DateTime? seenAt;
  final bool threadOpen;

  bool get hasNotices => notices.isNotEmpty;
  int get unread => notices.where((n) => seenAt == null || n.at.isAfter(seenAt!)).length;
  VoubyNotice? get latest => notices.isEmpty ? null : notices.last;

  VoubyState copyWith({bool? loaded, List<VoubyNotice>? notices, DateTime? seenAt, bool? threadOpen, bool clearSeen = false}) =>
      VoubyState(
        loaded: loaded ?? this.loaded,
        notices: notices ?? this.notices,
        seenAt: clearSeen ? null : (seenAt ?? this.seenAt),
        threadOpen: threadOpen ?? this.threadOpen,
      );
}

/// The Vouby chat moves to Archived chats [after] once it was seen, but never while the thread is open, a chat is being
/// selected, something still needs an answer, it is already archived, or there is something unread.
bool voubyShouldAutoArchive({
  required DateTime now,
  required DateTime? lastSeenAt,
  required int unread,
  required bool threadOpen,
  required bool selecting,
  required bool archived,
  bool pendingAction = false,
  Duration after = voubyAutoArchiveAfter,
}) {
  if (lastSeenAt == null || archived || threadOpen || selecting || pendingAction || unread > 0) return false;
  return !now.isBefore(lastSeenAt.add(after));
}

class VoubyController extends Notifier<VoubyState> {
  String? _uid;

  String _nKey(String uid) => 'vouby_notices:$uid';
  String _sKey(String uid) => 'vouby_seen:$uid';
  String _wKey(String uid) => 'vouby_welcome:$uid';

  @override
  VoubyState build() {
    final uid = ref.watch(authUserProvider).value;
    _uid = uid;
    if (uid != null) unawaited(_load(uid));
    return const VoubyState();
  }

  Future<void> _load(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _uid != uid) return;
      var list = <VoubyNotice>[];
      final raw = prefs.getString(_nKey(uid));
      if (raw != null) {
        list = [for (final j in (jsonDecode(raw) as List)) ?VoubyNotice.fromJson(j)];
      }
      final seen = prefs.getInt(_sKey(uid));
      state = VoubyState(loaded: true, notices: list, seenAt: seen == null ? null : DateTime.fromMillisecondsSinceEpoch(seen));
    } catch (_) {
      if (ref.mounted) state = const VoubyState(loaded: true);
    }
  }

  Future<void> _save() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_nKey(uid), jsonEncode([for (final n in state.notices) n.toJson()]));
      final s = state.seenAt;
      if (s == null) {
        await prefs.remove(_sKey(uid));
      } else {
        await prefs.setInt(_sKey(uid), s.millisecondsSinceEpoch);
      }
    } catch (_) {}
  }

  /// A new notice. It brings Vouby back to the main list (if archived), adds to the badge and, with [popup], shows the
  /// phone's notification.
  Future<void> add(VoubyKind kind, String title, String body, {bool popup = true, DateTime? at}) async {
    if (!ref.mounted || _uid == null) return;
    final now = at ?? DateTime.now();
    final n = VoubyNotice(id: now.microsecondsSinceEpoch, kind: kind, title: title, body: body, at: now);
    final list = [...state.notices, n];
    state = state.copyWith(notices: list.length > 60 ? list.sublist(list.length - 60) : list);
    ref.read(chatArchiveProvider.notifier).unarchive([voubyId]);
    await _save();
    if (popup && ref.mounted) {
      try {
        await ref.read(localNotifierProvider).showNotice(id: 7000 + (n.id % 1000), title: 'Vouby', body: title);
      } catch (_) {}
    }
  }

  /// Once per account: the first notice, so the Vouby chat exists and explains itself.
  Future<void> seedWelcome() async {
    final uid = _uid;
    if (uid == null || !state.loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_wKey(uid)) ?? false) return;
      await prefs.setBool(_wKey(uid), true);
      if (state.hasNotices) return;
      await add(
        VoubyKind.welcome,
        'Welcome to Vouby notices',
        'Backups, your recovery PIN and new devices signing in to your account will show up here. You cannot reply to this chat.',
        popup: false,
      );
    } catch (_) {}
  }

  void openThread() {
    if (!state.threadOpen) state = state.copyWith(threadOpen: true);
  }

  /// Leaving the thread: everything counts as seen now, and the 3 minutes start.
  void closeThread() {
    state = state.copyWith(threadOpen: false, seenAt: DateTime.now());
    unawaited(_save());
  }

  /// "Delete chat" on Vouby: removes the notices from this phone.
  Future<void> clear() async {
    state = state.copyWith(notices: const [], clearSeen: true, threadOpen: false);
    await _save();
  }

  /// True when the 3 minutes are over and Vouby may move to the archive now.
  bool dueForArchive({DateTime? now, Duration after = voubyAutoArchiveAfter}) {
    final archived = ref.read(chatArchiveProvider).has(voubyId);
    return voubyShouldAutoArchive(
          now: now ?? DateTime.now(),
          lastSeenAt: state.seenAt,
          unread: state.unread,
          threadOpen: state.threadOpen,
          selecting: chatSelectionActive.value,
          archived: archived,
          after: after,
        ) &&
        state.hasNotices;
  }
}

final voubyProvider = NotifierProvider<VoubyController, VoubyState>(VoubyController.new);
