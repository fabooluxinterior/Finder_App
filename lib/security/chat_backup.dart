import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:play_services_block_store/play_services_block_store.dart';

import 'secure_kv.dart';

/// Where the backup key can live outside the phone's own private storage. On Android it is Google's Block Store: it is tied to
/// the Google account on the phone and, with a screen lock, synced end-to-end encrypted, so it comes back after a reinstall or
/// on a new phone. Vouby's server never sees it.
abstract class CloudKeyStore {
  Future<Uint8List?> read(String name);
  Future<bool> write(String name, Uint8List bytes);
}

class BlockStoreKeyStore implements CloudKeyStore {
  /// Google's call can wait forever on a phone without Play services or a screen lock; never let it block a backup.
  static const _wait = Duration(seconds: 8);

  bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<Uint8List?> read(String name) async {
    if (!_supported) return null;
    try {
      return await PlayServicesBlockStore.retrieveBytes(name).timeout(_wait);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String name, Uint8List bytes) async {
    if (!_supported) return false;
    try {
      return await PlayServicesBlockStore.saveBytes(name, bytes).timeout(_wait);
    } catch (_) {
      return false;
    }
  }
}

@visibleForTesting
class MemoryCloudKeyStore implements CloudKeyStore {
  final map = <String, Uint8List>{};
  bool failWrites = false;

  @override
  Future<Uint8List?> read(String name) async => map[name];

  @override
  Future<bool> write(String name, Uint8List bytes) async {
    if (failWrites) return false;
    map[name] = bytes;
    return true;
  }
}

/// Locks and opens the chat history for the backup. Everything happens on the phone: AES-256-GCM with a random key that is kept in
/// the phone's secure storage and a copy in [CloudKeyStore]. The server only ever receives the locked bytes.
///
/// File layout: 1 byte format (1) + 12 byte nonce + ciphertext + 16 byte tag. The plain text is gzip-compressed JSON.
class ChatBackupCrypto {
  ChatBackupCrypto({required this.kv, required this.cloud});
  final SecureKv kv;
  final CloudKeyStore cloud;

  static const format = 1;
  static final _aes = AesGcm.with256bits();

  String _localName(String uid) => 'chatbackup:key:$uid';
  String _cloudName(String uid) => 'vouby_chat_backup_key_$uid';

  /// The key for this account: the one on the phone, else the one from Google. Creates a new one only when [create] is true and
  /// no key exists anywhere. Makes sure the Google copy exists whenever a key is returned.
  Future<void> _tail = Future.value();

  /// One at a time: two backups starting together (timer + button) must never each invent a different key.
  Future<Uint8List?> key(String uid, {required bool create}) {
    final done = Completer<Uint8List?>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await _key(uid, create: create));
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  Future<Uint8List?> _key(String uid, {required bool create}) async {
    Uint8List? k;
    final local = await kv.read(_localName(uid));
    if (local != null) {
      try {
        k = base64Decode(local);
      } catch (_) {}
    }
    k ??= await cloud.read(_cloudName(uid));
    if (k != null && k.length != 32) k = null;
    if (k == null) {
      if (!create) return null;
      final r = Random.secure();
      k = Uint8List.fromList(List<int>.generate(32, (_) => r.nextInt(256)));
    }
    if (local == null) await kv.write(_localName(uid), base64Encode(k));
    // Idempotent: keeps the Google copy fresh and covers a phone that had no Google copy yet.
    if (await cloud.read(_cloudName(uid)) == null) await cloud.write(_cloudName(uid), k);
    return k;
  }

  /// True when a Google copy of the key exists (so a restore on a fresh install can work).
  Future<bool> cloudCopyExists(String uid) async => (await cloud.read(_cloudName(uid))) != null;

  Future<Uint8List> seal(String uid, Uint8List plain) async {
    final k = await key(uid, create: true);
    final box = await _aes.encrypt(gzip.encode(plain), secretKey: SecretKey(k!), aad: utf8.encode('vouby-chat-backup:$uid'));
    return Uint8List.fromList([format, ...box.concatenation()]);
  }

  /// Null when this phone has no key for the account, or the file is not a backup made with it.
  Future<Uint8List?> open(String uid, Uint8List sealed) async {
    if (sealed.length < 1 + 12 + 16 || sealed.first != format) return null;
    final k = await key(uid, create: false);
    if (k == null) return null;
    try {
      final box = SecretBox.fromConcatenation(sealed.sublist(1), nonceLength: 12, macLength: 16);
      final plain = await _aes.decrypt(box, secretKey: SecretKey(k), aad: utf8.encode('vouby-chat-backup:$uid'));
      return Uint8List.fromList(gzip.decode(plain));
    } catch (_) {
      return null;
    }
  }
}
