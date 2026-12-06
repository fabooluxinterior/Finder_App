import 'dart:async';

import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/providers.dart';
import 'package:finder_app/security/secure_kv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Backend extends DemoBackend {
  _Backend(this.online, this.grant);
  bool online;
  final bool grant;

  @override
  String? get currentUserId => 'u1';

  @override
  Stream<String?> authChanges() => Stream.value('u1');

  @override
  Future<bool> serverPremium() async {
    if (!online) throw TimeoutException('offline');
    return grant;
  }
}

class _Purchases extends DemoPurchases {
  _Purchases(super.backend);
  @override
  Future<bool> isFastTrackActive() async => throw TimeoutException('offline');
}

void main() {
  Future<bool> read(_Backend b, MemorySecureKv kv) async {
    final c = ProviderContainer(
      overrides: [
        authUserProvider.overrideWithValue(const AsyncData('u1')),
        backendProvider.overrideWithValue(b),
        purchasesProvider.overrideWithValue(_Purchases(b)),
        secureKvProvider.overrideWithValue(kv),
      ],
    );
    addTearDown(c.dispose);
    return c.read(premiumProvider.future);
  }

  test('Fast-Track is remembered, so chats still open without internet', () async {
    final kv = MemorySecureKv();
    final b = _Backend(true, true);
    expect(await read(b, kv), isTrue);
    b.online = false;
    expect(await read(b, kv), isTrue); // offline: the last answer is used
  });

  test('someone who never had Fast-Track stays without it offline', () async {
    final kv = MemorySecureKv();
    final b = _Backend(false, false);
    expect(await read(b, kv), isFalse);
  });
}
