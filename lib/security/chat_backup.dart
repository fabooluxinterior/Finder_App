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
  ChatBackupCrypto({required this.kv, required this.cloud, this.kdf = 1});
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

  // ------------------------------------------------------------------ PIN ----

  /// How the PIN becomes a key. 1 = Argon2id (19 MiB, 2 passes), the setting used on phones. 0 = tiny, for tests only.
  final int kdf;
  static const _pinAad = 'vouby-chat-backup-pin:';
  static const headerLength = 16 + 1 + 12 + 32 + 16; // salt, kdf id, wrap nonce, wrapped key, tag

  String _pinName(String uid) => 'chatbackup:pin:$uid';

  /// True when a recovery PIN was set on this phone (its locked key copy is kept next to the key).
  Future<bool> hasPin(String uid) async => (await kv.read(_pinName(uid))) != null;

  /// Sets or changes the recovery PIN: the backup key is locked with a key made from the PIN (Argon2id) and that locked copy
  /// travels inside every backup file. The PIN itself is never stored or sent.
  Future<void> setPin(String uid, String pin) async {
    final k = await key(uid, create: true);
    final salt = Uint8List.fromList(List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    final wk = await _derive(pin, salt, kdf);
    final box = await _aes.encrypt(k!, secretKey: SecretKey(wk), aad: utf8.encode('$_pinAad$uid'));
    await kv.write(_pinName(uid), base64Encode([...salt, kdf, ...box.concatenation()]));
  }

  static Future<Uint8List> _derive(String pin, Uint8List salt, int kdf) async =>
      Uint8List.fromList(await compute(_deriveSync, [pin, salt, kdf]));

  static Future<List<int>> _deriveSync(List<Object> a) async {
    final kdf = a[2] as int;
    final algo = Argon2id(parallelism: 1, memory: kdf == 1 ? 19456 : 64, iterations: kdf == 1 ? 2 : 1, hashLength: 32);
    final k = await algo.deriveKeyFromPassword(password: a[0] as String, nonce: a[1] as Uint8List);
    return k.extractBytes();
  }

  Future<Uint8List> seal(String uid, Uint8List plain) async {
    final k = await key(uid, create: true);
    final box = await _aes.encrypt(gzip.encode(plain), secretKey: SecretKey(k!), aad: utf8.encode('vouby-chat-backup:$uid'));
    final hdr = await kv.read(_pinName(uid));
    if (hdr != null) {
      try {
        final h = base64Decode(hdr);
        if (h.length == headerLength) return Uint8List.fromList([2, ...h, ...box.concatenation()]);
      } catch (_) {}
    }
    return Uint8List.fromList([1, ...box.concatenation()]);
  }

  /// True when the file carries a PIN-locked key.
  static bool hasPinHeader(Uint8List sealed) => sealed.isNotEmpty && sealed.first == 2 && sealed.length > 1 + headerLength + 28;

  Uint8List _body(Uint8List sealed) => sealed.first == 2 ? sealed.sublist(1 + headerLength) : sealed.sublist(1);

  Future<Uint8List?> _decrypt(String uid, Uint8List body, Uint8List k) async {
    try {
      final box = SecretBox.fromConcatenation(body, nonceLength: 12, macLength: 16);
      final plain = await _aes.decrypt(box, secretKey: SecretKey(k), aad: utf8.encode('vouby-chat-backup:$uid'));
      return Uint8List.fromList(gzip.decode(plain));
    } catch (_) {
      return null;
    }
  }

  /// With the key already on this phone (or Google's copy). Null when this phone has no key for the account, or the file was
  /// made with another key: then a PIN-locked file can still be opened with [openWithPin].
  Future<Uint8List?> open(String uid, Uint8List sealed) async {
    if (sealed.length < 1 + 12 + 16 || (sealed.first != 1 && sealed.first != 2)) return null;
    if (sealed.first == 2 && !hasPinHeader(sealed)) return null;
    final k = await key(uid, create: false);
    if (k == null) return null;
    return _decrypt(uid, _body(sealed), k);
  }

  /// Opens a PIN-locked backup on a fresh install. A wrong PIN gives null. On success the key and the PIN-locked copy are kept on
  /// this phone, so new backups keep working with the same PIN.
  Future<Uint8List?> openWithPin(String uid, Uint8List sealed, String pin) async {
    if (!hasPinHeader(sealed)) return null;
    final h = sealed.sublist(1, 1 + headerLength);
    final salt = Uint8List.fromList(h.sublist(0, 16));
    final id = h[16];
    if (id != 0 && id != 1) return null;
    try {
      final wk = await _derive(pin, salt, id);
      final box = SecretBox.fromConcatenation(h.sublist(17), nonceLength: 12, macLength: 16);
      final k = Uint8List.fromList(await _aes.decrypt(box, secretKey: SecretKey(wk), aad: utf8.encode('$_pinAad$uid')));
      if (k.length != 32) return null;
      final plain = await _decrypt(uid, _body(sealed), k);
      if (plain == null) return null;
      await kv.write(_localName(uid), base64Encode(k));
      await cloud.write(_cloudName(uid), k);
      await kv.write(_pinName(uid), base64Encode(h));
      return plain;
    } catch (_) {
      return null;
    }
  }
}
