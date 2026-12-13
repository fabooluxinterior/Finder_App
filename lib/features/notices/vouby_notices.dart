import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/vouby_broadcast.dart';
import '../../providers.dart';
import '../chats/chat_archive.dart';

final _ticketNo = RegExp(r'VB-[A-Z0-9]+');

/// The ticket number inside a support notice title (for example "Reply from the team · VB-9C2LQ"), or null.
String? ticketNoOf(String title) => _ticketNo.firstMatch(title)?.group(0);

/// Short chat-style heading for a support update: what happened, then the ticket number.
String ticketNoticeTitle(String kind, String serverTitle) {
  final no = ticketNoOf(serverTitle);
  final what = switch (kind) {
    'ticket_created' => 'Request received',
    'ticket_reply' => 'Reply from the team',
    'ticket_waiting_for_user' => 'We need your reply',
    'ticket_resolved' => 'Resolved',
    'ticket_closed' => 'Closed',
    _ => serverTitle,
  };
  return no == null ? what : '$what · $no';
}

/// The server's own text, except the generic "open My tickets" line for a request that needs the user's reply.
String ticketNoticeBody(String kind, String serverBody) =>
    kind == 'ticket_waiting_for_user' && serverBody == 'Open My tickets to see the details.'
    ? 'Open your request to answer the team.'
    : serverBody;

/// How long Vouby stays in the main list after you last looked at its notices.
const voubyAutoArchiveAfter = Duration(minutes: 3);

enum VoubyKind { welcome, backupSaved, pinOn, pinChanged, newDevice, broadcast, ticket }

/// One card in the Vouby thread. Notices are written on this phone from things that really happened (a backup was
/// saved, the recovery PIN changed, another device signed in); nothing in them is secret.
@immutable
class VoubyNotice {
  const VoubyNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.at,
    this.broadcast,
  });
  final int id;
  final VoubyKind kind;
  final String title;
  final String body;
  final DateTime at;

  /// Set for a message sent from the admin dashboard (category, image, link button).
  final VoubyBroadcastRow? broadcast;

  Map<String, dynamic> toJson() => {
    'id': id,
    'k': kind.name,
    't': title,
    'b': body,
    'a': at.millisecondsSinceEpoch,
    if (broadcast != null) 'bc': broadcast!.toJson(),
  };

  static VoubyNotice? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final kind = VoubyKind.values.where((k) => k.name == j['k']).firstOrNull;
      if (kind == null) return null;
      final bc = j['bc'];
      return VoubyNotice(
        broadcast: bc is Map ? VoubyBroadcastRow.fromJson(bc.cast<String, dynamic>()) : null,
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
  String _bKey(String uid) => 'vouby_bc_since:$uid';
  String _tKey(String uid) => 'vouby_tickets_seen:$uid';
  bool _syncing = false;
  bool _syncingTickets = false;

  /// Support updates shown in this chat: request received, team reply, needs your reply, resolved or closed.
  static const _ticketKinds = {'ticket_created', 'ticket_reply', 'ticket_waiting_for_user', 'ticket_resolved', 'ticket_closed'};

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
    _markOpened();
  }

  /// Tells the server which messages were seen (once each), so the dashboard can show how many opened them.
  void _markOpened() {
    final fresh = [
      for (final n in state.notices)
        if (n.broadcast != null && !n.broadcast!.opened) n.broadcast!.id,
    ];
    if (fresh.isEmpty) return;
    _patchBroadcasts(fresh.toSet(), (b) => b.copyWith(opened: true));
    final backend = ref.read(backendProvider);
    for (final id in fresh) {
      unawaited(backend.markVoubyBroadcast(id, click: false));
    }
  }

  /// The button on a message was tapped.
  void markClicked(String broadcastId) {
    final n = state.notices.where((n) => n.broadcast?.id == broadcastId).firstOrNull;
    if (n == null || n.broadcast!.clicked) return;
    _patchBroadcasts({broadcastId}, (b) => b.copyWith(clicked: true));
    unawaited(ref.read(backendProvider).markVoubyBroadcast(broadcastId, click: true));
  }

  void _patchBroadcasts(Set<String> ids, VoubyBroadcastRow Function(VoubyBroadcastRow) f) {
    state = state.copyWith(
      notices: [
        for (final n in state.notices)
          if (n.broadcast != null && ids.contains(n.broadcast!.id))
            VoubyNotice(id: n.id, kind: n.kind, title: n.title, body: n.body, at: n.at, broadcast: f(n.broadcast!))
          else
            n,
      ],
    );
    unawaited(_save());
  }

  /// Fetches messages the dashboard sent to this account and adds the new ones to the thread. Any new one brings Vouby back
  /// to the main list and counts as unread. The phone popup (if one was chosen) comes from the push, so none is shown here.
  Future<int> syncBroadcasts() async {
    final uid = _uid;
    if (uid == null || !state.loaded || _syncing || !ref.mounted) return 0;
    _syncing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final sinceMs = prefs.getInt(_bKey(uid));
      final rows = await ref
          .read(backendProvider)
          .voubyBroadcasts(since: sinceMs == null ? null : DateTime.fromMillisecondsSinceEpoch(sinceMs));
      if (!ref.mounted || _uid != uid || rows.isEmpty) return 0;
      final known = {
        for (final n in state.notices)
          if (n.broadcast != null) n.broadcast!.id,
      };
      final fresh = [
        for (final r in rows)
          if (!known.contains(r.id))
            VoubyNotice(
              id: r.deliveredAt.microsecondsSinceEpoch,
              kind: VoubyKind.broadcast,
              title: r.title,
              body: r.body,
              at: r.deliveredAt,
              broadcast: r,
            ),
      ];
      final newest = rows.map((r) => r.deliveredAt.millisecondsSinceEpoch).reduce((a, b) => a > b ? a : b);
      await prefs.setInt(_bKey(uid), newest + 1); // the server keeps microseconds: start just after the newest
      if (fresh.isEmpty) return 0;
      final list = [...state.notices, ...fresh]..sort((a, b) => a.at.compareTo(b.at));
      state = state.copyWith(notices: list.length > 60 ? list.sublist(list.length - 60) : list);
      ref.read(chatArchiveProvider.notifier).unarchive([voubyId]);
      await _save();
      if (state.threadOpen) _markOpened();
      return fresh.length;
    } catch (_) {
      return 0;
    } finally {
      _syncing = false;
    }
  }

  /// Copies new support-ticket updates (the same ones as the bell notifications) into this chat. Each is added once. On the
  /// first run on a phone the existing ones are only remembered, so old updates do not flood the chat. The phone's popup
  /// already comes from the notification itself, so none is shown here.
  Future<int> syncTickets() async {
    final uid = _uid;
    if (uid == null || !state.loaded || _syncingTickets || !ref.mounted) return 0;
    _syncingTickets = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_tKey(uid));
      final rows = await ref.read(backendProvider).notifications();
      if (!ref.mounted || _uid != uid) return 0;
      final mine = [
        for (final n in rows)
          if (_ticketKinds.contains(n.kind)) n,
      ];
      final known = {...?stored};
      if (stored == null) {
        await prefs.setStringList(_tKey(uid), [for (final n in mine) '${n.id}']);
        return 0;
      }
      final fresh = [
        for (final n in mine)
          if (!known.contains('${n.id}')) n,
      ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (fresh.isEmpty) return 0;
      await prefs.setStringList(_tKey(uid), [...known, for (final n in fresh) '${n.id}']);
      final added = [
        for (final n in fresh)
          VoubyNotice(
            id: n.createdAt.microsecondsSinceEpoch + n.id,
            kind: VoubyKind.ticket,
            title: ticketNoticeTitle(n.kind, n.title),
            body: ticketNoticeBody(n.kind, n.body),
            at: n.createdAt,
          ),
      ];
      final list = [...state.notices, ...added]..sort((a, b) => a.at.compareTo(b.at));
      state = state.copyWith(notices: list.length > 60 ? list.sublist(list.length - 60) : list);
      ref.read(chatArchiveProvider.notifier).unarchive([voubyId]);
      await _save();
      return added.length;
    } catch (_) {
      return 0;
    } finally {
      _syncingTickets = false;
    }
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
