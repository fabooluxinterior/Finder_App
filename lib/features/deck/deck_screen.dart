import 'package:flutter/material.dart';
import 'package:flutter_card_swiper/flutter_card_swiper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';

import '../../core/brand.dart';
import '../../core/errors.dart';
import '../../core/feedback.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/follow_request.dart';
import '../../models/profile.dart';
import '../../providers.dart';
import '../match/match_screen.dart';
import '../../models/plans.dart';
import '../paywall/paywall_sheet.dart';
import '../plans/feature_gate.dart';
import '../plans/plan_sheets.dart';
import '../profile/profile_detail_screen.dart';
import 'profile_card.dart';
import '../profile_builder/icebreaker_sheet.dart';

class DeckScreen extends ConsumerStatefulWidget {
  const DeckScreen({super.key});

  @override
  ConsumerState<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends ConsumerState<DeckScreen> {
  final _controller = CardSwiperController();
  List<PublicProfile>? _cards;
  int _top = 0;
  bool _exhausted = false;

  /// Free swipes left today. Counted down here as you swipe so the chip stays right without asking the server each time.
  int? _swipesLeft;

  /// Profiles that already got a request (via a prompt reply): the card
  /// leaves the deck without sending a second request.
  final _alreadyRequested = <String>{};

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    ref.invalidate(feedProvider);
    final fresh = await ref.read(feedProvider.future);
    if (!mounted) return;
    setState(() {
      _cards = fresh;
      _top = 0;
      _exhausted = fresh.isEmpty;
    });
    _prefetch(0);
  }

  /// Decode the next few photos ahead of time so cards never appear blank.
  void _prefetch(int from) {
    final cards = _cards;
    if (cards == null) return;
    for (final p in cards.skip(from).take(3)) {
      // Same providers (and sizes) ProfilePhoto uses, so the cache hits.
      for (final provider in [
        ProfilePhoto.provider(p.primaryPhoto, ProfilePhoto.screenDecodeWidth(context)),
        ProfilePhoto.provider(p.primaryPhoto, 40),
      ]) {
        if (provider != null) precacheImage(provider, context).catchError((_) {});
      }
    }
  }

  bool _onSwipe(int previous, int? current, CardSwiperDirection direction) {
    final profile = _cards![previous];
    final follow = direction == CardSwiperDirection.right;
    // Sound + haptic on the commit frame, together with the card leaving.
    follow ? Fx.instance.request() : Fx.instance.pass();
    _top = current ?? _cards!.length;
    if (current == null) setState(() => _exhausted = true);
    _prefetch(_top + 1);
    if (!_alreadyRequested.remove(profile.id)) _commit(profile, follow: follow);
    return true;
  }

  Future<void> _commit(PublicProfile p, {required bool follow}) async {
    try {
      final outcome = await ref.read(backendProvider).swipe(p.id, follow: follow);
      if (!mounted) return;
      final cur = _swipesLeft ?? ref.read(featureGateProvider).value?.limits.swipesLeft;
      if (cur != null) setState(() => _swipesLeft = (cur - 1).clamp(0, freeSwipesPerDay));
      if (outcome == SwipeOutcome.requested) {
        showSnack(context, 'Request sent to ${p.firstName}', icon: PhosphorIconsFill.paperPlaneTilt);
        return;
      }
      if (outcome != SwipeOutcome.matched) return;
      ref.invalidate(connectionsProvider);
      ref.invalidate(incomingRequestsProvider);
      final me = await ref.read(myProfileProvider.future);
      if (!mounted) return;
      await showMatch(context, me: me, them: p);
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.code == AppErrorCode.limitReached) {
        // The server says today's swipes are used up: the card comes back and the plans sheet opens.
        setState(() => _swipesLeft = 0);
        _reload();
        showDailyLimitSheet(context);
      } else {
        showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
      }
    }
  }

  /// Brings the last passed person back to the top of the deck. Free 3, Peek 15, Spotlight 30 a month.
  Future<void> _rewind() async {
    try {
      final id = await ref.read(backendProvider).rewindLastPass();
      if (!mounted) return;
      if (id == null) {
        showSnack(context, 'Nothing to rewind yet.');
        return;
      }
      final person = await ref.read(backendProvider).profileCard(id);
      ref.invalidate(featureGateProvider);
      if (!mounted) return;
      setState(() {
        final cards = [...?_cards];
        cards.removeWhere((x) => x.id == id);
        cards.insert(_top.clamp(0, cards.length), person);
        _cards = cards;
        _exhausted = false;
      });
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.code == AppErrorCode.limitReached) {
        showPaywall(context, reason: PaywallReason.rewind);
      } else {
        showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
      }
    }
  }

  Future<void> _reply(PublicProfile p, ProfilePrompt prompt) async {
    final outcome = await showIcebreakerSheet(context, p, prompt);
    if (outcome == null || !mounted) return;
    _alreadyRequested.add(p.id);
    _controller.swipe(CardSwiperDirection.right);
    if (outcome == SwipeOutcome.matched) {
      ref.invalidate(connectionsProvider);
      final me = await ref.read(myProfileProvider.future);
      if (mounted) await showMatch(context, me: me, them: p);
    } else {
      showSnack(context, 'Reply sent with your request to ${p.firstName}', icon: PhosphorIconsFill.paperPlaneTilt);
    }
  }

  void _openProfile(PublicProfile p) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: Motion.of(context, Motion.sheet),
        reverseTransitionDuration: Motion.of(context, Motion.medium),
        pageBuilder: (_, _, _) => ProfileDetailScreen(
          profile: p,
          onReplied: () {
            _alreadyRequested.add(p.id);
            _controller.swipe(CardSwiperDirection.right);
          },
          onPass: () => _controller.swipe(CardSwiperDirection.left),
          onRequest: () => _controller.swipe(CardSwiperDirection.right),
        ),
        transitionsBuilder: (_, a, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Motion.easeOut),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(feedProvider);
    // New Discovery preferences: start the deck again so it shows only who the new choices allow.
    ref.listen<int>(discoveryEpochProvider, (_, _) => _reload());
    // Someone you just connected with never stays in the deck.
    ref.listen<AsyncValue<List<Connection>>>(connectionsProvider, (prev, next) {
      final ids = next.value?.map((x) => x.profile.id).toSet() ?? const <String>{};
      final cards = _cards;
      if (cards != null && cards.any((p) => ids.contains(p.id))) _reload();
    });
    final gate = featureGate(ref);
    ref.listen<AsyncValue<FeatureGate>>(featureGateProvider, (_, next) {
      final v = next.value;
      if (v != null) setState(() => _swipesLeft = v.limits.swipesLeft);
    });
    final swipesLeft = _swipesLeft ?? gate.limits.swipesLeft;
    final myCity = ref.watch(myProfileProvider).value?.city;
    final showSpotlight = gate.showDistrictSpotlight && myCity != null && gate.spotlight.liveDistricts.contains(myCity);
    // extendBody: the shell already adds the tab bar to the bottom padding.
    final bottomBar = MediaQuery.paddingOf(context).bottom;

    if (_cards == null && feed.hasValue) {
      _cards = feed.value;
      _exhausted = _cards!.isEmpty;
      WidgetsBinding.instance.addPostFrameCallback((_) => _prefetch(0));
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                children: [
                  const VoubyWordmark(size: 28),
                  const Spacer(),
                  // District Spotlight appears only once the district is live (100 active users).
                  if (showSpotlight)
                    SpotlightButton(
                      active: gate.spotlight.isActive(DateTime.now()),
                      onTap: () => showDistrictSpotlightSheet(context),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _deckBody(feed, bottomBar)),
                  if (swipesLeft != null && _cards != null && !_exhausted)
                    Positioned(top: 6, left: 28, child: _QuotaChip(left: swipesLeft)),
                  if (_cards != null && !_exhausted)
                    Positioned(
                      left: 104,
                      bottom: bottomBar + 32,
                      child: _RewindButton(left: gate.limits.rewindsLeft, onTap: _rewind),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _deckBody(AsyncValue<List<PublicProfile>> feed, double bottomBar) {
    return _cards == null
        ? (feed.hasError
              ? _Empty(
                  icon: PhosphorIconsRegular.wifiSlash,
                  title: 'Couldn’t load profiles',
                  body: 'Check your connection and try again.',
                  action: 'Try again',
                  onAction: _reload,
                )
              : const _DeckSkeleton())
        : _exhausted
        ? _Empty(
            icon: PhosphorIconsRegular.sparkle,
            title: 'You’re all caught up',
            body: 'New people join every day. Profiles you passed come back after 7 days.',
            action: 'Refresh',
            onAction: _reload,
          )
        : CardSwiper(
            key: ValueKey(_cards),
            controller: _controller,
            cardsCount: _cards!.length,
            numberOfCardsDisplayed: _cards!.length >= 2 ? 2 : 1,
            isLoop: false,
            initialIndex: _top.clamp(0, _cards!.length - 1),
            duration: Motion.of(context, const Duration(milliseconds: 220)),
            threshold: 35,
            maxAngle: 12,
            scale: 0.95,
            backCardOffset: const Offset(0, 12),
            padding: EdgeInsets.fromLTRB(12, 0, 12, bottomBar + 6),
            allowedSwipeDirection: const AllowedSwipeDirection.symmetric(horizontal: true),
            onSwipe: _onSwipe,
            cardBuilder: (context, index, dx, dy) {
              final p = _cards![index];
              return ProfileCard(
                profile: p,
                dragX: index == _top ? dx : 0,
                interactive: index == _top,
                onTap: () => _openProfile(p),
                onPass: () => _controller.swipe(CardSwiperDirection.left),
                onRequest: () => _controller.swipe(CardSwiperDirection.right),
                onReply: (prompt) => _reply(p, prompt),
              );
            },
          );
  }
}

/// "18 / 25 swipes left today" (Free only).
class _QuotaChip extends StatelessWidget {
  const _QuotaChip({required this.left});
  final int left;

  @override
  Widget build(BuildContext context) {
    final out = left <= 0;
    final c = context.fc;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: out ? c.accent : Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(99),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!out) ...[const Icon(PhosphorIconsFill.lightning, size: 13, color: Colors.white), const SizedBox(width: 6)],
          Text(
            '$left / $freeSwipesPerDay swipes left today',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: out ? c.paper : Colors.white),
          ),
        ],
      ),
    );
  }
}

/// The counter-clockwise arrow, drawn in code.
class _RewindGlyph extends CustomPainter {
  const _RewindGlyph();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 256, size.height / 256);
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(80, 96)
        ..lineTo(32, 96)
        ..lineTo(32, 48),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(48, 96)
        ..arcToPoint(const Offset(42, 160), radius: const Radius.circular(88), largeArc: true),
      p,
    );
  }

  @override
  bool shouldRepaint(_RewindGlyph old) => false;
}

/// Undo the last pass, with the rewinds left this month.
class _RewindButton extends StatelessWidget {
  const _RewindButton({required this.left, required this.onTap});
  final int left;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Rewind, $left left this month',
      child: SizedBox(
        width: 60,
        height: 60,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: const Color(0xFF161618),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF2C2C2E)),
              ),
              alignment: Alignment.center,
              child: const CustomPaint(size: Size.square(26), painter: _RewindGlyph()),
            ),
            Positioned(
              top: -4,
              right: -4,
              child: Container(
                constraints: const BoxConstraints(minWidth: 22),
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: const Color(0xFF0B0B0C), width: 2),
                ),
                alignment: Alignment.center,
                child: Text(
                  '$left',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.paper),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.body, required this.action, required this.onAction});
  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: c.muted),
            const SizedBox(height: 14),
            Text(title, style: t.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 20),
            PillButton(label: action, dark: false, expand: false, height: 46, onTap: onAction),
          ],
        ),
      ),
    );
  }
}

/// Shown while profiles load, instead of an empty screen.
class _DeckSkeleton extends StatefulWidget {
  const _DeckSkeleton();

  @override
  State<_DeckSkeleton> createState() => _DeckSkeletonState();
}

class _DeckSkeletonState extends State<_DeckSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Semantics(
      label: 'Loading profiles',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (_, _) => Container(
            decoration: BoxDecoration(
              color: Color.lerp(c.surface, c.hair, _pulse.value * 0.6),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: c.hair),
            ),
            alignment: Alignment.bottomLeft,
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 150,
                  height: 26,
                  decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(8)),
                ),
                const SizedBox(height: 12),
                Container(
                  width: 220,
                  height: 14,
                  decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(7)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
