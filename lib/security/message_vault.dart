import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/message.dart';
import 'secure_kv.dart';

/// Decrypted conversation history kept only on this device, inside the
/// platform keystore-backed store. The server never holds plaintext.
class MessageVault {
  MessageVault(this._kv);
  final SecureKv _kv;
  static const _maxPerThread = 500;

  /// Goes up every time any history is written, so the chat backup knows there is something new to save.
  static final ValueNotifier<int> changes = ValueNotifier(0);
  static void _touch() => changes.value++;

  /// Every read-modify-write runs one after the other. Without this, a message arriving at the same moment
  /// as "mark as read" could write back its older copy and bring the unread count back.
  Future<void> _tail = Future.value();
  Future<T> _serial<T>(Future<T> Function() f) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await f());
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  String _key(String me, String peer) => 'vault:$me:$peer';
  String _seenKey(String me) => 'vault:$me:_seen';

  Future<List<ChatMessage>> load(String me, String peer) async {
    final raw = await _kv.read(_key(me, peer));
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((e) => ChatMessage.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<List<ChatMessage>> upsert(String me, String peer, ChatMessage m) => _serial(() => _upsert(me, peer, m));

  Future<List<ChatMessage>> _upsert(String me, String peer, ChatMessage m) async {
    final list = await load(me, peer);
    final i = list.indexWhere((x) => x.id == m.id);
    if (i >= 0) {
      list[i] = m;
    } else {
      list.add(m);
    }
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final trimmed = list.length > _maxPerThread ? list.sublist(list.length - _maxPerThread) : list;
    await _kv.write(_key(me, peer), jsonEncode(trimmed.map((e) => e.toJson()).toList()));
    _touch();
    return trimmed;
  }

  Future<List<ChatMessage>> update(String me, String peer, ChatMessage Function(ChatMessage) f) =>
      _serial(() => _update(me, peer, f));

  Future<List<ChatMessage>> _update(String me, String peer, ChatMessage Function(ChatMessage) f) async {
    final list = (await load(me, peer)).map(f).toList();
    await _kv.write(_key(me, peer), jsonEncode(list.map((e) => e.toJson()).toList()));
    _touch();
    return list;
  }

  /// "Delete for me": drops these messages from this phone's copy only (the other person keeps theirs).
  Future<List<ChatMessage>> remove(String me, String peer, Set<String> ids) => _serial(() async {
    final list = (await load(me, peer)).where((x) => !ids.contains(x.id)).toList();
    await _kv.write(_key(me, peer), jsonEncode(list.map((e) => e.toJson()).toList()));
    _touch();
    return list;
  });

  Future<void> deleteThread(String me, String peer) => _kv.delete(_key(me, peer));

  /// Client message ids already accepted (replay / duplicate guard).
  Future<bool> markSeen(String me, String senderId, String clientId) async {
    final raw = await _kv.read(_seenKey(me));
    final seen = raw == null ? <String>[] : (jsonDecode(raw) as List).cast<String>();
    final tag = '$senderId:$clientId';
    if (seen.contains(tag)) return false;
    seen.add(tag);
    await _kv.write(_seenKey(me), jsonEncode(seen.length > 5000 ? seen.sublist(seen.length - 5000) : seen));
    return true;
  }

  /// Every saved thread of [me] for the chat backup: peer id (or "_seen") -> the stored JSON text.
  Future<Map<String, String>> exportEntries(String me) async {
    final prefix = 'vault:$me:';
    final all = await _kv.readAll();
    return {
      for (final e in all.entries)
        if (e.key.startsWith(prefix) && e.key.length > prefix.length) e.key.substring(prefix.length): e.value,
    };
  }

  /// Threads that really hold messages (the "_seen" list is not a chat).
  static int chatCount(Map<String, String> entries) {
    var n = 0;
    for (final e in entries.entries) {
      if (e.key == '_seen') continue;
      try {
        if ((jsonDecode(e.value) as List).isNotEmpty) n++;
      } catch (_) {}
    }
    return n;
  }

  /// Puts a backup back. Nothing already on this phone is lost: messages are merged by id (what is here wins), and the
  /// replay-guard list is the union of both. Returns the number of chats restored.
  Future<int> importEntries(String me, Map<String, String> entries) => _serial(() async {
    var restored = 0;
    for (final e in entries.entries) {
      try {
        final key = _key(me, e.key);
        final incoming = jsonDecode(e.value) as List;
        final existingRaw = await _kv.read(key);
        final existing = existingRaw == null ? <dynamic>[] : jsonDecode(existingRaw) as List;
        if (e.key == '_seen') {
          final union = <String>{...existing.cast<String>(), ...incoming.cast<String>()}.toList();
          await _kv.write(key, jsonEncode(union.length > 5000 ? union.sublist(union.length - 5000) : union));
          continue;
        }
        final byId = <String, ChatMessage>{};
        for (final m in incoming) {
          final msg = ChatMessage.fromJson((m as Map).cast<String, dynamic>());
          byId[msg.id] = msg;
        }
        for (final m in existing) {
          final msg = ChatMessage.fromJson((m as Map).cast<String, dynamic>());
          byId[msg.id] = msg; // what is on this phone wins
        }
        final list = byId.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        final trimmed = list.length > _maxPerThread ? list.sublist(list.length - _maxPerThread) : list;
        await _kv.write(key, jsonEncode(trimmed.map((x) => x.toJson()).toList()));
        if (trimmed.isNotEmpty) restored++;
      } catch (_) {
        // One damaged thread must not stop the rest.
      }
    }
    _touch();
    return restored;
  });
}
