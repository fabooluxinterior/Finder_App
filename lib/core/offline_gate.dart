import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'config.dart';
import 'skeleton.dart';

/// Remembers (on this phone only) that this account already passed every start-up check (two-step, policies, setup), so
/// the app can open without internet. Nothing is skipped on a first sign-in, after a policy update, or after sign-out.
class OfflineGate {
  OfflineGate._();
  static String _key(String uid) => 'gate_ok_$uid';
  static String get _stamp => 'v${AppConfig.policyVersion}';

  static final _memory = <String>{};

  @visibleForTesting
  static void reset() => _memory.clear();

  static Future<void> remember(WidgetRef ref, String uid) async {
    if (!_memory.add(uid)) return;
    try {
      await ref.read(secureKvProvider).write(_key(uid), _stamp);
    } catch (_) {}
  }

  static Future<bool> known(WidgetRef ref, String uid) async {
    if (_memory.contains(uid)) return true;
    try {
      final ok = await ref.read(secureKvProvider).read(_key(uid)) == _stamp;
      if (ok) _memory.add(uid);
      return ok;
    } catch (_) {
      return false;
    }
  }
}

/// Shown while a start-up check is waiting for the server. If it takes too long (or fails) and this account is already
/// known, the app opens anyway; otherwise it keeps waiting / shows the retry message.
class GateWaiting extends ConsumerStatefulWidget {
  const GateWaiting({super.key, required this.uid, required this.open, this.error, this.onRetry});
  final String uid;
  final Widget Function() open;
  final Object? error;
  final VoidCallback? onRetry;

  @override
  ConsumerState<GateWaiting> createState() => _GateWaitingState();
}

class _GateWaitingState extends ConsumerState<GateWaiting> {
  bool? _known;
  bool _late = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    OfflineGate.known(ref, widget.uid).then((k) {
      if (mounted) setState(() => _known = k);
    });
    _t = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _late = true);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final failed = widget.error != null;
    if (_known == true && (failed || _late)) return widget.open();
    if (failed && _known == false) {
      return Scaffold(
        body: SafeArea(child: NoInternetView(onRetry: widget.onRetry)),
      );
    }
    return const AppLoadingSkeleton();
  }
}
