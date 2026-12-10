import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/follow_request.dart';
import '../../providers.dart';

/// The id the chat list uses for the in-app "Vouby" notices thread (it is not a person).
const voubyId = '@vouby';

/// Set while one or more chats are selected (long press), so timers such as the Vouby auto-archive wait.
final ValueNotifier<bool> chatSelectionActive = ValueNotifier(false);

/// Which chats this person archived, and when. Archiving only hides a chat from the main list: nothing is deleted.
@immutable
class ChatArchiveState {
  const ChatArchiveState({this.loaded = false, this.at = const {}});
  final bool loaded;

  /// Chat id (a person's id, or [voubyId]) to the time it was archived.
  final Map<String, DateTime> at;

  bool has(String id) => at.containsKey(id);
  Set<String> get ids => at.keys.toSet();

  ChatArchiveState add(Iterable<String> ids, DateTime now) =>
      ChatArchiveState(loaded: true, at: {...at, for (final i in ids) i: now});

  ChatArchiveState remove(Iterable<String> ids) {
    final drop = ids.toSet();
    return ChatArchiveState(
      loaded: true,
      at: {
        for (final e in at.entries)
          if (!drop.contains(e.key)) e.key: e.value,
      },
    );
  }

  /// Archived chats that got something new since they were archived (an incoming message, or a call) come back to the
  /// main list, like on other messengers. Returns the ids to bring back.
  Set<String> cameBack(Iterable<Connection> all) {
    final out = <String>{};
    for (final c in all) {
      final when = at[c.profile.id];
      if (when == null) continue;
      final last = c.lastAt;
      if (c.unread > 0 && last != null && last.isAfter(when)) out.add(c.profile.id);
    }
    return out;
  }

  String toJson() => jsonEncode({for (final e in at.entries) e.key: e.value.millisecondsSinceEpoch});

  static ChatArchiveState fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return const ChatArchiveState(loaded: true);
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return ChatArchiveState(
        loaded: true,
        at: {for (final e in m.entries) e.key: DateTime.fromMillisecondsSinceEpoch((e.value as num).toInt())},
      );
    } catch (_) {
      return const ChatArchiveState(loaded: true);
    }
  }
}

/// Archive state, kept on this phone per account (SharedPreferences) so it survives restarts and sign-out/sign-in.
class ChatArchiveController extends Notifier<ChatArchiveState> {
  String? _uid;

  String _key(String uid) => 'chat_archive:$uid';

  @override
  ChatArchiveState build() {
    final uid = ref.watch(authUserProvider).value;
    _uid = uid;
    if (uid != null) unawaited(_load(uid));
    return const ChatArchiveState();
  }

  Future<void> _load(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _uid != uid) return;
      state = ChatArchiveState.fromJson(prefs.getString(_key(uid)));
    } catch (_) {
      if (ref.mounted) state = const ChatArchiveState(loaded: true);
    }
  }

  Future<void> _save() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await (await SharedPreferences.getInstance()).setString(_key(uid), state.toJson());
    } catch (_) {}
  }

  void archive(Iterable<String> ids) {
    state = state.add(ids, DateTime.now());
    unawaited(_save());
  }

  void unarchive(Iterable<String> ids) {
    if (!ids.any(state.has)) return;
    state = state.remove(ids);
    unawaited(_save());
  }

  /// Brings back the archived chats that got something new.
  void reconcile(List<Connection> all) {
    final back = state.cameBack(all);
    if (back.isNotEmpty) unarchive(back);
  }
}

final chatArchiveProvider = NotifierProvider<ChatArchiveController, ChatArchiveState>(ChatArchiveController.new);
