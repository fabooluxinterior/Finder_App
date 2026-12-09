import 'dart:convert';

import 'package:finder_app/models/message.dart';
import 'package:finder_app/security/chat_backup.dart';
import 'package:finder_app/security/message_vault.dart';
import 'package:finder_app/security/secure_kv.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage _m(int i) => ChatMessage(
  id: 'm$i',
  senderId: 'peer',
  receiverId: 'me',
  content: 'hi $i',
  isRead: false,
  createdAt: DateTime.utc(2026, 11, 12, 10, i),
);

void main() {
  test('seal/open round trip, and the key survives a reinstall through the Google copy', () async {
    final cloud = MemoryCloudKeyStore();
    final a = ChatBackupCrypto(kv: MemorySecureKv(), cloud: cloud);
    final plain = utf8.encode('{"peer":"[]"}');
    final sealed = await a.seal('u1', plain);
    expect(sealed.length, greaterThan(29));
    expect(await a.open('u1', sealed), plain);
    // New install: empty phone storage, same Google copy.
    final b = ChatBackupCrypto(kv: MemorySecureKv(), cloud: cloud);
    expect(await b.open('u1', sealed), plain);
  });

  test('no key / wrong key / tampered file -> null', () async {
    final a = ChatBackupCrypto(kv: MemorySecureKv(), cloud: MemoryCloudKeyStore());
    final sealed = await a.seal('u1', utf8.encode('secret'));
    final other = ChatBackupCrypto(kv: MemorySecureKv(), cloud: MemoryCloudKeyStore());
    expect(await other.open('u1', sealed), isNull);
    expect(await a.open('u2', sealed), isNull);
    final bad = sealed.sublist(0)..[sealed.length - 1] ^= 1;
    expect(await a.open('u1', bad), isNull);
  });

  test('vault export/import merges and never loses what is on the phone', () async {
    final src = MessageVault(MemorySecureKv());
    await src.upsert('me', 'peer', _m(1));
    await src.upsert('me', 'peer', _m(2));
    final out = await src.exportEntries('me');
    expect(MessageVault.chatCount(out), 1);

    final dst = MessageVault(MemorySecureKv());
    await dst.upsert('me', 'peer', _m(3));
    expect(await dst.importEntries('me', out), 1);
    final ids = (await dst.load('me', 'peer')).map((e) => e.id).toSet();
    expect(ids, {'m1', 'm2', 'm3'});
  });

  test('two backups at the same moment share one key', () async {
    final c = ChatBackupCrypto(kv: MemorySecureKv(), cloud: MemoryCloudKeyStore());
    final r = await Future.wait([c.seal('u1', utf8.encode('a')), c.seal('u1', utf8.encode('b'))]);
    expect(await c.open('u1', r[0]), utf8.encode('a'));
    expect(await c.open('u1', r[1]), utf8.encode('b'));
  });
}
