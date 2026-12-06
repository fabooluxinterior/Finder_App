import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finder_app/core/config.dart';
import 'package:finder_app/core/offline_gate.dart';
import 'package:finder_app/providers.dart';
import 'package:finder_app/security/secure_kv.dart';

void main() {
  Future<void> pump(WidgetTester t, MemorySecureKv kv, Object? err) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [secureKvProvider.overrideWithValue(kv)],
        child: MaterialApp(
          home: GateWaiting(uid: 'u1', error: err, open: () => const Text('HOME'), onRetry: () {}),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 50));
  }

  testWidgets('known account opens offline when the check fails', (t) async {
    final kv = MemorySecureKv();
    await kv.write('gate_ok_u1', 'v${AppConfig.policyVersion}');
    await pump(t, kv, Exception('offline'));
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('unknown account sees a retry message, never a black screen', (t) async {
    await pump(t, MemorySecureKv(), Exception('offline'));
    expect(find.text('No internet connection'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
  });
}
