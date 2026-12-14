import 'dart:async';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/media_cache.dart' show mediaDropped;
import 'data/backend.dart';
import 'data/media_service.dart';
import 'data/music_taste_client.dart';
import 'data/local_notifier.dart';
import 'data/purchases_service.dart';
import 'data/push_service.dart';
import 'models/call_log.dart';
import 'models/fun_lines.dart';
import 'models/access.dart';
import 'models/plans.dart';
import 'models/follow_request.dart';
import 'models/message.dart';
import 'models/music_taste.dart';
import 'models/presence.dart';
import 'models/profile.dart';
import 'models/profile_update.dart';
import 'security/secure_kv.dart';

/// Overridden in main() with the Supabase or demo implementation.
final backendProvider = Provider<FinderBackend>((ref) => throw UnimplementedError());
final purchasesProvider = Provider<PurchasesService>((ref) => throw UnimplementedError());
final mediaProvider = Provider<MediaService>((ref) => MediaService());

/// The phone's encrypted key-value storage. Overridden in main(); screens that don't need it never read it.
// ignore: invalid_use_of_visible_for_testing_member
final secureKvProvider = Provider<SecureKv>((ref) => MemorySecureKv());

final authUserProvider = StreamProvider<String?>((ref) => ref.watch(backendProvider).authChanges());

/// Moves on whenever photos are dropped from this phone because they were deleted on the server.
final mediaDroppedProvider = Provider<int>((ref) {
  void changed() => ref.invalidateSelf();
  mediaDropped.addListener(changed);
  ref.onDispose(() => mediaDropped.removeListener(changed));
  return mediaDropped.value;
});

final myProfileProvider = FutureProvider<PublicProfile?>((ref) async {
  ref.watch(mediaDroppedProvider);
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return null;
  return ref.watch(backendProvider).myProfile();
});

final myPrivateProfileProvider = FutureProvider<PrivateProfile>((ref) async {
  ref.watch(myProfileProvider);
  return ref.watch(backendProvider).myPrivateProfile();
});

/// Ticks whenever requests, connections or incoming messages change.
final socialTickProvider = StreamProvider<int>((ref) async* {
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return;
  var n = 0;
  yield n;
  await for (final _ in ref.watch(backendProvider).socialChanges()) {
    yield ++n;
  }
});

/// Fast-Track / trial access: the server decides (paid plan or free trial); a
/// RevenueCat entitlement only adds to it, and its failures are ignored.
class PremiumNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final uid = ref.watch(authUserProvider).value;
    if (uid == null) return false;
    final purchases = ref.watch(purchasesProvider);
    // Billing problems (for example no store key in this build) must never hide
    // the access the server has granted (paid plan or free trial).
    try {
      await purchases.identify(uid);
    } catch (_) {}
    // null = could not ask (no internet). Then the last answer is used, so Chats and messages still open offline.
    Future<bool?> ask(Future<bool> f) => f.timeout(const Duration(seconds: 6)).then<bool?>((v) => v).catchError((_) => null);
    final results = await Future.wait([ask(purchases.isFastTrackActive()), ask(ref.watch(backendProvider).serverPremium())]);
    final kv = ref.read(secureKvProvider);
    final key = 'premium_last_$uid';
    if (results.any((v) => v == true)) {
      try {
        await kv.write(key, '1|${DateTime.now().millisecondsSinceEpoch}');
      } catch (_) {}
      return true;
    }
    if (results.every((v) => v != null)) {
      try {
        await kv.write(key, '0|${DateTime.now().millisecondsSinceEpoch}');
      } catch (_) {}
      return false;
    }
    try {
      final parts = (await kv.read(key))?.split('|');
      if (parts != null && parts.length == 2) {
        final fresh = DateTime.now().millisecondsSinceEpoch - int.parse(parts[1]) < const Duration(days: 14).inMilliseconds;
        if (fresh) return parts[0] == '1';
      }
    } catch (_) {}
    return false;
  }

  Future<bool> purchase() async {
    final ok = await ref.read(purchasesProvider).purchaseFastTrack();
    if (ok) _unlock();
    return ok;
  }

  /// Buys Vouby Peek or Vouby Spotlight.
  Future<bool> purchasePlan(PlanTier tier) async {
    final ok = await ref.read(purchasesProvider).purchasePlan(tier);
    if (ok) _unlock();
    return ok;
  }

  Future<bool> restore() async {
    final ok = await ref.read(purchasesProvider).restore();
    if (ok) _unlock();
    return ok;
  }

  void _unlock() {
    state = const AsyncData(true);
    ref.invalidate(incomingRequestsProvider);
  }
}

final premiumProvider = AsyncNotifierProvider<PremiumNotifier, bool>(PremiumNotifier.new);

/// 'demo' while the server's demo-payment window is open (closed testing), else 'live'.
final paymentsModeProvider = FutureProvider<String>((ref) async {
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return 'live';
  try {
    return await ref.watch(backendProvider).paymentsMode();
  } catch (_) {
    return 'live';
  }
});

bool isPremium(WidgetRef ref) => ref.watch(premiumProvider).value ?? false;

/// Bumped when Discovery preferences are saved, so the Discover deck starts over with the new rules
/// (the deck keeps its own list of cards while you swipe, so a refetch alone would not change it).
class DiscoveryEpoch extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final discoveryEpochProvider = NotifierProvider<DiscoveryEpoch, int>(DiscoveryEpoch.new);

final feedProvider = FutureProvider<List<PublicProfile>>((ref) async {
  ref.watch(authUserProvider);
  return ref.watch(backendProvider).fetchFeed();
});

final incomingRequestsProvider = FutureProvider<IncomingRequests>((ref) async {
  ref.watch(socialTickProvider);
  ref.watch(premiumProvider);
  return ref.watch(backendProvider).incomingRequests();
});

final connectionsProvider = FutureProvider<List<Connection>>((ref) async {
  ref.watch(socialTickProvider);
  return ref.watch(backendProvider).connections();
});

/// People you blocked (only you ever see this).
final blockedUsersProvider = FutureProvider.autoDispose<List<BlockedUser>>((ref) async {
  ref.watch(socialTickProvider);
  return ref.watch(backendProvider).blockedUsers();
});

final privateProfileProvider = FutureProvider.family<PrivateProfile, String>((ref, userId) async {
  ref.watch(socialTickProvider);
  return ref.watch(backendProvider).privateProfileOf(userId);
});

/// How the app picks its look: always light, always dark, or follow the phone. Stored on this phone (SharedPreferences),
/// so it survives restarts and sign-out. Until someone chooses, the app keeps its original dark look.
const _themeModeKey = 'theme_mode';

ThemeMode parseThemeMode(String? raw) => switch (raw) {
  'light' => ThemeMode.light,
  'system' => ThemeMode.system,
  _ => ThemeMode.dark,
};

String themeModeName(ThemeMode m) => switch (m) {
  ThemeMode.light => 'light',
  ThemeMode.system => 'system',
  ThemeMode.dark => 'dark',
};

/// Read once at start-up (before the first frame) so the app never flashes the wrong look.
Future<ThemeMode> loadThemeMode() async {
  try {
    return parseThemeMode((await SharedPreferences.getInstance()).getString(_themeModeKey));
  } catch (_) {
    return ThemeMode.dark;
  }
}

final initialThemeModeProvider = Provider<ThemeMode>((ref) => ThemeMode.dark);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ref.watch(initialThemeModeProvider);

  Future<void> set(ThemeMode mode) async {
    state = mode;
    try {
      await (await SharedPreferences.getInstance()).setString(_themeModeKey, themeModeName(mode));
    } catch (_) {
      // Storage unavailable: the choice still applies until the app closes.
    }
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

/// What the other person is doing in this chat (clears itself if the signal stops).
final peerStateProvider = StreamProvider.autoDispose.family<PeerState, String>(
  (ref, peerId) => withDecay(ref.watch(backendProvider).watchPeerState(peerId)),
);

/// Whether this phone tells the other person when you type, record or send a photo.
class SharePresenceNotifier extends AsyncNotifier<bool> {
  static const _key = 'share_presence';
  @override
  Future<bool> build() async => (await SharedPreferences.getInstance()).getBool(_key) ?? true;

  Future<void> set(bool on) async {
    state = AsyncData(on);
    await (await SharedPreferences.getInstance()).setBool(_key, on);
  }
}

final sharePresenceProvider = AsyncNotifierProvider<SharePresenceNotifier, bool>(SharePresenceNotifier.new);

final messagesProvider = StreamProvider.autoDispose.family<List<ChatMessage>, String>(
  (ref, peerId) => ref.watch(backendProvider).watchMessages(peerId),
);

/// Finished voice calls with one person, newest first, loaded in pages of 50 (up to 200: the same stretch of history the
/// chat shows) and refreshed the moment one of my calls changes. A failure only means the chat shows messages alone.
final chatCallsProvider = StreamProvider.autoDispose.family<List<CallLog>, String>((ref, peerId) async* {
  final backend = ref.watch(backendProvider);
  Future<List<CallLog>> load() async {
    final out = <CallLog>[];
    try {
      DateTime? before;
      for (var page = 0; page < 4; page++) {
        final rows = await backend.chatCalls(peerId, before: before);
        out.addAll(rows);
        if (rows.length < 50) break;
        before = rows.last.createdAt;
      }
    } catch (_) {
      /* no calls to show */
    }
    return out;
  }

  yield await load();
  await for (final _ in backend.callChanges()) {
    yield await load();
  }
});

/// The owner's photo slots (in order, including uploads still in review).
final photoSlotsProvider = FutureProvider<List<PhotoSlot>>((ref) async {
  ref.watch(myProfileProvider);
  return ref.watch(backendProvider).photoSlots();
});

/// The owner's music connection. Cached for the session; the server caches
/// the Spotify import for 12 h, so swipes and feeds never hit Spotify.
final musicStateProvider = FutureProvider<MusicState>((ref) async {
  ref.watch(authUserProvider);
  return ref.watch(backendProvider).musicState();
});

/// Searches iTunes and Wikimedia from the phone. Tests override it with a fake HTTP client.
final musicTasteClientProvider = Provider<MusicTasteClient>((ref) {
  final c = MusicTasteClient();
  ref.onDispose(c.close);
  return c;
});

/// A song's cover when the stored taste has none (profiles added by hand, older saves): looked up on Apple Music from the phone,
/// once per song for the session. Null when it cannot be found or the phone is offline.
final songArtProvider = FutureProvider.family<String?, ({String name, String artist})>((ref, k) async {
  try {
    final r = await ref.watch(musicTasteClientProvider).searchSongs('${k.name} ${k.artist}'.trim());
    return r.isEmpty ? null : r.first.art;
  } catch (_) {
    return null;
  }
});

/// Someone's Music Taste (artists + songs). Refetched when a profile is saved.
final musicTasteProvider = FutureProvider.family<MusicTaste, String>((ref, userId) async {
  ref.watch(authUserProvider);
  return ref.watch(backendProvider).musicTasteOf(userId);
});

/// Full profile cards (with shared artists/interests), kept for the session
/// so reopening a profile doesn't refetch.
final profileCardProvider = FutureProvider.family<PublicProfile, String>((ref, userId) async {
  // A photo this phone had stored was deleted or replaced on the server (its owner changed it): fetch the card again so
  // it shows the new photo instead of the old, now missing, one.
  ref.watch(mediaDroppedProvider);
  final link = ref.keepAlive();
  Future<void>.delayed(const Duration(minutes: 10), link.close);
  return ref.watch(backendProvider).profileCard(userId);
});

/// Profile details introduced after launch that this user is missing. Refreshes
/// whenever the profile changes (saving a detail removes it).
final profileUpdatesProvider = FutureProvider<List<ProfileUpdate>>((ref) async {
  final me = await ref.watch(myProfileProvider.future);
  if (me == null || !me.isOnboarded) return const [];
  try {
    return await ref.watch(backendProvider).profileUpdates();
  } catch (_) {
    return const []; // never block the app on this
  }
});

/// The person's own admin-given Premium (null when none). Private: only this account's own call can read it.
final myPremiumProvider = FutureProvider<MyPremium?>((ref) async {
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return null;
  ref.watch(socialTickProvider);
  try {
    return await ref.watch(backendProvider).myPremium();
  } catch (_) {
    return null;
  }
});

/// Plan, trial dates and due reminders, from the server. Refreshes with
/// social changes and purchases.
final accessStatusProvider = FutureProvider<AccessStatus>((ref) async {
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return const AccessStatus();
  ref.watch(socialTickProvider);
  ref.watch(premiumProvider);
  try {
    return await ref.watch(backendProvider).accessStatus();
  } catch (_) {
    return const AccessStatus();
  }
});

final pushServiceProvider = Provider<PushService>((ref) => const NoopPush());

/// Notification-bar alerts raised by the app itself (no Firebase needed).
final localNotifierProvider = Provider<LocalNotifier>((ref) => const NoopLocalNotifier());

/// The chat the user is looking at right now (no alert for messages in it).
class OpenChatNotifier extends Notifier<String?> {
  @override
  String? build() => null;
  void open(String? peerId) => state = peerId;
  void closeIf(String peerId) {
    // The chat screen calls this as it goes away; by then the provider itself may already be gone.
    if (!ref.mounted) return;
    if (state == peerId) state = null;
  }
}

final openChatProvider = NotifierProvider<OpenChatNotifier, String?>(OpenChatNotifier.new);

/// Whether this phone should show popup notifications (default on; the user can switch it off).
class PushEnabledNotifier extends AsyncNotifier<bool> {
  static const _key = 'push_enabled';
  @override
  Future<bool> build() async => (await SharedPreferences.getInstance()).getBool(_key) ?? true;

  Future<void> set(bool on) async {
    final push = ref.read(pushServiceProvider);
    final backend = ref.read(backendProvider);
    await (await SharedPreferences.getInstance()).setBool(_key, on);
    state = AsyncData(on);
    if (!push.available) return;
    if (on) {
      await start();
    } else {
      final token = await push.currentToken();
      if (token != null) await backend.unregisterPushToken(token).catchError((_) {});
      await push.deleteToken();
    }
  }

  /// Registers this phone for popups (asks permission the first time). Never throws.
  Future<void> start() async {
    final push = ref.read(pushServiceProvider);
    if (!push.available || ref.read(authUserProvider).value == null) return;
    if (!(state.value ?? await future)) return;
    try {
      final token = await push.requestToken();
      if (token != null) await ref.read(backendProvider).registerPushToken(token);
    } catch (_) {}
  }
}

final pushEnabledProvider = AsyncNotifierProvider<PushEnabledNotifier, bool>(PushEnabledNotifier.new);

/// In-app notices (trial reminders, ticket updates, moderation notices).
final notificationsProvider = FutureProvider<List<AppNotification>>((ref) async {
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return const [];
  ref.watch(socialTickProvider);
  ref.watch(accessStatusProvider);
  try {
    return await ref.watch(backendProvider).notifications();
  } catch (_) {
    return const [];
  }
});

/// Fun Malayalam lines from the dashboard (the built-in ones until the server answers).
final funLinesProvider = FutureProvider<FunLines>((ref) => ref.watch(backendProvider).funLines());

/// Days a connection must wait before calling opens.
final callUnlockDaysProvider = FutureProvider<int>((ref) => ref.watch(backendProvider).callUnlockDays());

/// Whether a connected person is in the app right now (for the green dot). Checked now and every 15 s while a row is on screen;
/// people you are not connected to (or who blocked you) read as offline, because the server shows presence only to connections.
final peerOnlineProvider = StreamProvider.autoDispose.family<bool, String>((ref, peerId) {
  final backend = ref.watch(backendProvider);
  final out = StreamController<bool>();
  Future<void> poll() async {
    try {
      final p = await backend.peerPresence(peerId);
      if (!out.isClosed) out.add(p?.online ?? false);
    } catch (_) {}
  }

  unawaited(poll());
  // Instant: the server pushes every change (came online, left the app). The slow poll is only a safety net, and also
  // catches a phone that vanished without saying goodbye.
  StreamSubscription<PeerPresence?>? live;
  try {
    live = backend.watchPeerPresence(peerId).listen((p) {
      if (!out.isClosed) out.add(p?.online ?? false);
    }, onError: (_) {});
  } catch (_) {}
  final timer = Timer.periodic(const Duration(seconds: 8), (_) => unawaited(poll()));
  ref.onDispose(() {
    live?.cancel();
    timer.cancel();
    out.close();
  });
  return out.stream;
});
