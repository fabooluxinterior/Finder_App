import '../plans/feature_gate.dart';
import '../backup/chat_backup_screen.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';

import '../../core/app_lifecycle.dart';
import '../../core/brand.dart';
import '../../core/feedback.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../data/push_service.dart';
import '../notifications/push_prompt.dart';
import '../../models/access.dart';
import '../../models/follow_request.dart';
import '../../models/security.dart';
import '../../providers.dart';
import '../chats/chat_archive.dart';
import '../chats/chat_list_kit.dart' show ChatPulses, Pulse;
import '../chats/chats_screen.dart';
import '../notices/vouby_notices.dart';
import '../notices/vouby_watcher.dart';
import 'fun_welcome.dart';
import '../calls/live_call_screen.dart';
import 'social_refresher.dart';
import '../deck/deck_screen.dart';
import '../match/match_screen.dart';
import '../profile/my_profile_screen.dart';
import '../profile_builder/profile_update_banner.dart';
import '../subscription/trial_banner.dart';
import '../update/update_banner.dart';
import '../verification/verification_screen.dart';
import '../verification/selfie_flow.dart' show selfieFlowOpen;
import '../verification/verified_celebration.dart';
import '../requests/requests_screen.dart';
import '../suggestions/suggestions_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  Timer? _presenceTimer;
  StreamSubscription<PushNotice>? _pushSub;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<AppNotification>? _noteSub;

  /// "Online" / "last seen" for people in your chats: a quiet ping while the app is open, only when
  /// "Show when I'm typing" (activity sharing) is on.
  Future<void> _beat() async {
    final st = WidgetsBinding.instance.lifecycleState; // null right after a cold start: the app is in front
    if (!mounted || (st != null && st != AppLifecycleState.resumed)) return;
    if (!(ref.read(sharePresenceProvider).value ?? true)) return;
    await ref.read(backendProvider).touchPresence();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _beat();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached) {
      // Screen locked, another app in front or app closed: no longer online, like WhatsApp.
      ref.read(backendProvider).presenceOffline();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _beat();
    _presenceTimer = Timer.periodic(const Duration(seconds: 25), (_) => _beat());
    // The phone's normal notification popup for every new notification, also while the app is open.
    // (In the background the server's push shows it; without push configured the app raises it itself.)
    _noteSub = ref.read(backendProvider).newNotifications().listen((n) async {
      if (!mounted) return;
      ref.invalidate(notificationsProvider);
      if (n.kind == 'vouby') unawaited(ref.read(voubyProvider.notifier).syncBroadcasts());
      if (n.kind.startsWith('ticket_')) unawaited(ref.read(voubyProvider.notifier).syncTickets());
      final foreground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (!foreground && ref.read(pushServiceProvider).available) return;
      if (!await ref.read(pushEnabledProvider.future)) return;
      await ref.read(localNotifierProvider).showNotice(id: n.id, title: n.title, body: n.body, kind: n.kind);
    }, onError: (_) {});
    final push = ref.read(pushServiceProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      askForPushOnce(context, ref);
      if (!push.available) return;
      _tokenSub = push.tokenRefreshes.listen((t) async {
        if (await ref.read(pushEnabledProvider.future)) ref.read(backendProvider).registerPushToken(t).catchError((_) {});
      });
      // With the app open there is no system notification and no banner: the list, badges and sound are enough.
      _pushSub = push.foregroundMessages.listen((m) {
        if (!mounted) return;
        if (m.kind != 'message') ref.invalidate(notificationsProvider);
        if (m.kind == 'vouby') unawaited(ref.read(voubyProvider.notifier).syncBroadcasts());
        Fx.instance.received();
      });
    });
  }

  /// A message arrived from someone whose chat isn't open: a banner while the app is
  /// in front, a notification-bar alert when it is in the background.
  Future<void> _announceNewMessages(List<Connection> before, List<Connection> now) async {
    final open = ref.read(openChatProvider);
    final unreadBefore = {for (final c in before) c.profile.id: c.unread};
    final enabled = await ref.read(pushEnabledProvider.future);
    for (final c in now) {
      if (c.unread <= (unreadBefore[c.profile.id] ?? 0) || c.profile.id == open) continue;
      // Always the phone's popup (never for the chat that is open). In the background with Firebase the
      // server already sends it; in front, or without Firebase, the app raises it.
      final foreground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (enabled && (foreground || !ref.read(pushServiceProvider).available)) {
        await ref.read(localNotifierProvider).showMessage(peerId: c.profile.id, name: c.profile.firstName);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _presenceTimer?.cancel();
    _pushSub?.cancel();
    _tokenSub?.cancel();
    _noteSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // New connections and new messages, announced from anywhere in the app.
    ref.listen<AsyncValue<List<Connection>>>(connectionsProvider, (prev, next) {
      final before = prev?.value;
      final now = next.value;
      if (before == null || now == null) return;
      final known = before.map((c) => c.profile.id).toSet();
      final fresh = now.where((c) => !known.contains(c.profile.id) && !MatchScreen.celebrated.contains(c.profile.id)).toList();
      if (fresh.length == 1) {
        // Someone accepted a request you sent.
        ref.read(myProfileProvider.future).then((me) {
          if (context.mounted) showMatch(context, me: me, them: fresh.single.profile, acceptedByThem: true);
        });
      } else {
        for (final c in fresh) {
          showSnack(context, 'You and ${c.profile.firstName} are connected', icon: PhosphorIconsFill.heart);
        }
      }
      _announceNewMessages(before, now);
      final unreadBefore = before.fold<int>(0, (s, c) => s + c.unread);
      final unreadNow = now.fold<int>(0, (s, c) => s + c.unread);
      if (unreadNow > unreadBefore) Fx.instance.received();
    });

    // Verification approved: every screen refreshes together, with a short celebration.
    ref.listen(verificationStatusProvider, (prev, next) {
      final was = prev?.value;
      if (next.value == VerificationStatus.approved && was != null && was != VerificationStatus.approved) {
        ref.invalidate(myProfileProvider);
        ref.invalidate(connectionsProvider);
        if (!selfieFlowOpen.value) showVerifiedCelebration(context);
      }
    });

    // The Requests tab counts people waiting plus people who viewed you in the last 24 hours.
    final pending =
        (ref.watch(incomingRequestsProvider).value?.count ?? 0) + (ref.watch(featureGateProvider).value?.viewerCount ?? 0);
    // The Chats tab counts conversations with something unread, not the number of messages.
    final vouby = ref.watch(voubyProvider);
    final voubyHidden = ref.watch(chatArchiveProvider).has(voubyId);
    final unread =
        (ref.watch(connectionsProvider).value?.where((c) => c.unread > 0).length ?? 0) +
        (!voubyHidden && vouby.unread > 0 ? 1 : 0);

    // Back: other tab -> Discover; Discover -> app goes to the background
    // (never closes, so you're never asked to sign in again).
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_tab != 0) {
          ChatPulses.closeSearch?.call();
          setState(() => _tab = 0);
        } else {
          sendAppToBackground();
        }
      },
      child: Scaffold(
        extendBody: true,
        body: Stack(
          children: [
            IndexedStack(
              index: _tab,
              children: const [DeckScreen(), SuggestionsScreen(), RequestsScreen(), ChatsScreen(), MyProfileScreen()],
            ),
            SocialRefresher(tab: _tab),
            const ChatBackupWatcher(),
            const VoubyWatcher(),
            const IncomingCallWatcher(),
            // "Your profile needs a small update" (only when a detail is missing).
            Builder(
              builder: (context) => Positioned(
                left: 12,
                right: 12,
                bottom: MediaQuery.paddingOf(context).bottom + 12,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FunWelcome(),
                    SizedBox(height: 8),
                    UpdateBanner(),
                    SizedBox(height: 8),
                    TrialNoticeBanner(),
                    SizedBox(height: 8),
                    ProfileUpdateBanner(),
                  ],
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: _TabBar(
          index: _tab,
          badges: [0, 0, pending, unread, 0],
          // Tab switches happen dozens of times a day: no animation.
          onTap: (i) {
            if (i != 3) ChatPulses.closeSearch?.call();
            setState(() => _tab = i);
          },
        ),
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.badges, required this.onTap});
  final int index;
  final List<int> badges;
  final ValueChanged<int> onTap;

  static const _labels = ['Discover', 'Suggestions', 'Requests', 'Chats', 'You'];
  static const _kinds = [TabKind.discover, TabKind.suggestions, TabKind.requests, TabKind.chats, TabKind.you];

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return RepaintBoundary(
      child: Container(
        padding: EdgeInsets.fromLTRB(6, 10, 6, bottom > 0 ? bottom : 14),
        decoration: BoxDecoration(
          color: c.paper,
          border: Border(top: BorderSide(color: c.line)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (var i = 0; i < _labels.length; i++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i != index) Fx.instance.tap();
                    onTap(i);
                  },
                  child: Semantics(
                    selected: i == index,
                    button: true,
                    label: badges[i] > 0 ? '${_labels[i]}, ${badges[i]} ${i == 3 ? 'unread chats' : 'new'}' : _labels[i],
                    excludeSemantics: true,
                    child: SizedBox(
                      height: 52,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              if (i == 3)
                                Pulse(
                                  controller: ChatPulses.chatsTab,
                                  child: TabIcon(
                                    kind: _kinds[i],
                                    active: i == index,
                                    color: i == index ? c.ink : c.muted,
                                    cutout: c.paper,
                                  ),
                                )
                              else
                                TabIcon(
                                  kind: _kinds[i],
                                  active: i == index,
                                  color: i == index ? c.ink : c.muted,
                                  cutout: c.paper,
                                ),
                              if (badges[i] > 0) Positioned(top: -6, right: -14, child: _Badge(count: badges[i])),
                            ],
                          ),
                          const SizedBox(height: 5),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _labels[i],
                              style: TextStyle(
                                fontSize: 13,
                                height: 1,
                                fontWeight: i == index ? FontWeight.w600 : FontWeight.w500,
                                color: i == index ? c.ink : c.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Orange count badge that springs in when it first appears.
class _Badge extends StatelessWidget {
  const _Badge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return TweenAnimationBuilder<double>(
      key: ValueKey(count),
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, const Duration(milliseconds: 420)),
      curve: Curves.easeOutBack,
      builder: (context, v, child) => Transform.scale(scale: v, child: child),
      child: Container(
        constraints: const BoxConstraints(minWidth: 20),
        height: 20,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
        child: Text(
          count > 99 ? '99+' : '$count',
          style: TextStyle(fontSize: 12, height: 1, fontWeight: FontWeight.w700, color: c.paper),
        ),
      ),
    );
  }
}
