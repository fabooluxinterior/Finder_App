import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers.dart';
import '../chats/chat_archive.dart';
import '../chats/chat_list_kit.dart';
import 'vouby_notices.dart';

/// Lives inside the signed-in app (next to the backup watcher). It starts the Vouby chat with its first notice, notices
/// when another device has signed in to the account, and moves Vouby to the archive 3 minutes after it was seen.
class VoubyWatcher extends ConsumerStatefulWidget {
  const VoubyWatcher({super.key, this.tick = const Duration(seconds: 10)});
  final Duration tick;

  @override
  ConsumerState<VoubyWatcher> createState() => _VoubyWatcherState();
}

class _VoubyWatcherState extends ConsumerState<VoubyWatcher> with WidgetsBindingObserver {
  Timer? _timer;
  bool _seeded = false;
  bool _archiving = false;
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(widget.tick, (_) => _tick());
    Future<void>.delayed(const Duration(seconds: 2), _tick);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkDevices());
      unawaited(ref.read(voubyProvider.notifier).syncBroadcasts());
      unawaited(ref.read(voubyProvider.notifier).syncTickets());
      unawaited(_tick());
    }
  }

  Future<void> _tick() async {
    if (!mounted) return;
    final v = ref.read(voubyProvider);
    if (!v.loaded || !ref.read(chatArchiveProvider).loaded) return;
    if (!_seeded) {
      _seeded = true;
      await ref.read(voubyProvider.notifier).seedWelcome();
      unawaited(_checkDevices());
    }
    // Messages sent from the dashboard: now, and then about once a minute while the app is open.
    if (_ticks++ % 6 == 0) {
      await ref.read(voubyProvider.notifier).syncBroadcasts();
      await ref.read(voubyProvider.notifier).syncTickets();
    }
    if (_archiving || !mounted || !ref.read(voubyProvider.notifier).dueForArchive()) return;
    _archiving = true;
    try {
      // The visible Chats screen plays the slide; when it is not on screen, Vouby just moves.
      final handled = await (ChatPulses.autoArchive?.call() ?? Future.value(false));
      if (!handled && mounted) ref.read(chatArchiveProvider.notifier).archive([voubyId]);
    } finally {
      _archiving = false;
    }
  }

  Future<void> _checkDevices() async {
    try {
      final b = ref.read(backendProvider);
      final uid = b.currentUserId;
      if (uid == null) return;
      final devices = await b.devices();
      final prefs = await SharedPreferences.getInstance();
      final key = 'vouby_devices:$uid';
      final known = prefs.getStringList(key);
      await prefs.setStringList(key, [for (final d in devices) d.id]);
      if (known == null || !mounted) return; // first run on this phone: remember them, say nothing
      final fresh = devices.where((d) => !d.isThisDevice && !known.contains(d.id)).take(3);
      for (final d in fresh) {
        if (!mounted) return;
        await ref
            .read(voubyProvider.notifier)
            .add(
              VoubyKind.newDevice,
              'New device signed in',
              '${d.label.isEmpty ? 'A new device' : d.label} signed in to your account. If this was not you, review your '
                  'devices and sign it out.',
            );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
