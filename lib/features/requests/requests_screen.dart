import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';

import '../../core/brand.dart';
import '../../core/errors.dart';
import '../../core/feedback.dart';
import '../../core/illustrations.dart';
import '../../core/skeleton.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/follow_request.dart';
import '../../models/plans.dart';
import '../plans/feature_gate.dart';
import '../../models/profile_catalog.dart';
import '../../providers.dart';
import '../match/match_screen.dart';
import '../paywall/paywall_sheet.dart';
import '../profile/profile_detail_screen.dart';

/// Received follow requests, and who viewed you. Without a plan the server returns only counts (RLS hides who
/// sent them), so the teasers show nothing identifying.
class RequestsScreen extends ConsumerStatefulWidget {
  const RequestsScreen({super.key});

  @override
  ConsumerState<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends ConsumerState<RequestsScreen> {
  /// 0 = Requests (opens first), 1 = Viewed you.
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final premium = isPremium(ref);
    final incoming = ref.watch(incomingRequestsProvider);
    final count = incoming.value?.count ?? 0;
    final gate = featureGate(ref);
    final viewed = gate.viewerCount;
    // extendBody: the shell already adds the tab bar to the bottom padding.
    final bottomBar = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: c.accent,
          onRefresh: () async {
            ref.invalidate(featureGateProvider);
            ref.invalidate(profileViewersProvider);
            final fresh = ref.refresh(incomingRequestsProvider.future);
            await fresh;
          },
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Requests', style: t.headlineMedium),
                      const SizedBox(height: 4),
                      Text(
                        _tab == 1
                            ? (viewed == 0
                                  ? 'No one has viewed your profile yet.'
                                  : '$viewed ${viewed == 1 ? 'person' : 'people'} viewed your profile in the last 24 hours.')
                            : count == 0
                            ? 'No one is waiting right now.'
                            : '$count ${count == 1 ? 'person wants' : 'people want'} to chat. Accept to open the conversation.',
                        style: TextStyle(fontSize: 15, height: 22 / 15, color: c.muted),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _TabChip(label: 'Requests', count: count, selected: _tab == 0, onTap: () => setState(() => _tab = 0)),
                          const SizedBox(width: 8),
                          _TabChip(
                            label: 'Viewed you',
                            count: viewed,
                            selected: _tab == 1,
                            onTap: () => setState(() => _tab = 1),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_tab == 1)
                ..._viewedSlivers(gate, bottomBar)
              else if (incoming.isLoading && !incoming.hasValue)
                const SliverToBoxAdapter(child: SizedBox(height: 200))
              else if (incoming.hasError && !incoming.hasValue)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: NoInternetView(onRetry: () => ref.invalidate(incomingRequestsProvider)),
                )
              else if (count == 0)
                SliverFillRemaining(hasScrollBody: false, child: _EmptyState(bottom: bottomBar))
              else if (!premium)
                SliverToBoxAdapter(
                  child: _LockedTeaser(count: count, bottom: bottomBar),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, bottomBar + 16),
                  sliver: SliverList.separated(
                    itemCount: incoming.value!.requests.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _RequestTile(request: incoming.value!.requests[i]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _viewedSlivers(FeatureGate gate, double bottomBar) {
    final viewers = ref.watch(profileViewersProvider);
    SliverFillRemaining emptyState() => SliverFillRemaining(
      hasScrollBody: false,
      child: _EmptyState(
        bottom: bottomBar,
        icon: PhosphorIconsFill.eye,
        title: 'No views yet',
        body: 'When someone opens your profile, they’ll appear here.',
      ),
    );
    // Nobody viewed you (the count is 0): show the quiet empty state straight away, never a blank screen while the list
    // loads or if it cannot be loaded.
    final none = gate.viewerCount == 0;
    if (viewers.isLoading && !viewers.hasValue) {
      return [
        if (none)
          emptyState()
        else
          const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
      ];
    }
    if (viewers.hasError && !viewers.hasValue) {
      return [
        if (none)
          emptyState()
        else
          SliverFillRemaining(hasScrollBody: false, child: NoInternetView(onRetry: () => ref.invalidate(profileViewersProvider))),
      ];
    }
    final list = viewers.value ?? const <ProfileViewer>[];
    // Nobody viewed you: the same quiet empty state on every plan, with no buttons.
    if (list.isEmpty) return [emptyState()];
    final preview = list.every((v) => v.preview);
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomBar + 16),
        sliver: SliverList.separated(
          itemCount: list.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            if (i == list.length) {
              if (preview) return const _ViewersUpsell();
              return gate.canSeeViewCounts ? const SizedBox.shrink() : const _AllTimeHint();
            }
            return preview ? _PreviewTile(viewer: list[i]) : _ViewerTile(viewer: list[i], showCount: gate.canSeeViewCounts);
          },
        ),
      ),
    ];
  }
}

/// "Requests" / "Viewed you" with an orange count badge.
class _TabChip extends StatelessWidget {
  const _TabChip({required this.label, required this.count, required this.selected, required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Pressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: count > 0 ? '$label, $count' : label,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        curve: Motion.easeOut,
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: selected ? c.ink : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? c.ink : c.hair),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: selected ? c.paper : c.ink),
            ),
            if (count > 0) ...[
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(minWidth: 22),
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                alignment: Alignment.center,
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.paper),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The text block every viewer row shares: "Name 26", "Kochi · Designer", "2h ago".
class _ViewerInfo extends StatelessWidget {
  const _ViewerInfo({required this.viewer, this.showCount = false});
  final ProfileViewer viewer;
  final bool showCount;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final v = viewer;
    final first = v.name.split(' ').first;
    final where = [if (v.city.isNotEmpty) v.city, if (v.occupation.isNotEmpty) v.occupation].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text.rich(
                TextSpan(
                  text: first,
                  children: [
                    TextSpan(
                      text: ' ${v.age}',
                      style: TextStyle(fontWeight: FontWeight.w400, color: c.ink2),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -0.2, color: c.ink),
              ),
            ),
            if (v.verified) ...[const SizedBox(width: 6), const VerifiedBadge(size: 16)],
          ],
        ),
        if (where.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            where,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: c.muted),
          ),
        ],
        const SizedBox(height: 3),
        Row(
          children: [
            Icon(PhosphorIconsRegular.clock, size: 12, color: c.muted),
            const SizedBox(width: 5),
            Text(agoLabel(v.lastViewedAt), style: TextStyle(fontSize: 12, color: c.muted)),
          ],
        ),
        if (showCount && v.viewCount > 1) ...[
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(999)),
            child: Text(
              'Viewed ${v.viewCount}×',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.accentText),
            ),
          ),
        ],
      ],
    );
  }
}

/// Free: someone viewed you. Name and details show, the photo is blurred, and the row does not open; a tap goes to the
/// plans.
class _PreviewTile extends StatelessWidget {
  const _PreviewTile({required this.viewer});
  final ProfileViewer viewer;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final v = viewer;
    return Pressable(
      onTap: () => showPaywall(context, reason: PaywallReason.viewers),
      scale: 0.99,
      semanticLabel: '${v.name.split(' ').first} viewed you. See plans to view.',
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: c.hair),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: 56,
                height: 56,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12, tileMode: TileMode.clamp),
                  // Decoded at a tiny size: there is nothing sharp to blur away.
                  child: ProfilePhoto(url: v.photoUrl, name: v.name, decodeWidth: 24, fadeIn: false),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(child: _ViewerInfo(viewer: v)),
          ],
        ),
      ),
    );
  }
}

/// Free, with viewers: the two ways forward, under the blurred rows.
class _ViewersUpsell extends StatelessWidget {
  const _ViewersUpsell();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          PillButton(
            label: 'See who viewed you',
            icon: PhosphorIconsFill.eye,
            onTap: () => showPaywall(context, reason: PaywallReason.viewers),
          ),
          const SizedBox(height: 10),
          PillButton(label: 'See plans', icon: PhosphorIconsFill.lightning, dark: false, onTap: () => showPaywall(context)),
        ],
      ),
    );
  }
}

/// Peek only: the way up to the all-time list.
class _AllTimeHint extends StatelessWidget {
  const _AllTimeHint();

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Pressable(
      onTap: () => showPaywall(context, reason: PaywallReason.viewers),
      scale: 0.98,
      semanticLabel: 'See all-time viewers with Vouby Spotlight',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: c.goldSoft, borderRadius: BorderRadius.circular(20)),
        child: Row(
          children: [
            Icon(PhosphorIconsFill.lightning, size: 18, color: c.gold),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Peek shows the last 24 hours. Vouby Spotlight shows everyone, and how many times.',
                style: TextStyle(fontSize: 13.5, height: 1.35, color: c.goldTitle),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewerTile extends ConsumerStatefulWidget {
  const _ViewerTile({required this.viewer, required this.showCount});
  final ProfileViewer viewer;
  final bool showCount;

  @override
  ConsumerState<_ViewerTile> createState() => _ViewerTileState();
}

class _ViewerTileState extends ConsumerState<_ViewerTile> {
  bool _busy = false;
  bool _sent = false;

  Future<void> _send() async {
    setState(() => _busy = true);
    Fx.instance.request();
    try {
      final outcome = await ref.read(backendProvider).swipe(widget.viewer.id, follow: true);
      ref.invalidate(feedProvider);
      ref.invalidate(connectionsProvider);
      ref.invalidate(featureGateProvider);
      if (!mounted) return;
      setState(() => _sent = true);
      if (outcome == SwipeOutcome.matched) {
        final me = await ref.read(myProfileProvider.future);
        final them = await ref.read(backendProvider).profileCard(widget.viewer.id);
        if (mounted) await showMatch(context, me: me, them: them);
      } else {
        showSnack(context, 'Request sent to ${widget.viewer.name.split(' ').first}', icon: PhosphorIconsFill.paperPlaneTilt);
      }
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.code == AppErrorCode.limitReached) {
        showPaywall(context, reason: PaywallReason.swipes);
      } else {
        showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final v = widget.viewer;
    final first = v.name.split(' ').first;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: c.hair),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(
              width: 56,
              height: 56,
              child: ProfilePhoto(url: v.photoUrl, name: v.name, decodeWidth: 160),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: _ViewerInfo(viewer: v, showCount: widget.showCount),
          ),
          const SizedBox(width: 8),
          Pressable(
            onTap: _busy || _sent ? null : _send,
            semanticLabel: 'Send request to $first',
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: _sent ? c.paper : c.accent,
                borderRadius: BorderRadius.circular(999),
                border: _sent ? Border.all(color: c.hair) : null,
              ),
              alignment: Alignment.center,
              child: _busy
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.paper))
                  : Text(
                      _sent ? 'Sent' : 'Send request',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _sent ? c.muted : c.paper),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.bottom,
    this.icon,
    this.title = 'No requests yet',
    this.body = 'When someone requests to follow you, they’ll appear here.',
  });
  final double bottom;
  final IconData? icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(32, 0, 32, bottom),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon ?? PhosphorIconsRegular.heart, size: 44, color: c.muted),
          const SizedBox(height: 12),
          Text(title, style: t.titleLarge),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
        ],
      ),
    );
  }
}

class _LockedTeaser extends StatelessWidget {
  const _LockedTeaser({required this.count, required this.bottom});
  final int count;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final tiles = count.clamp(1, 3);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottom + 16),
      child: Column(
        children: [
          // Placeholder request cards: shape only, nothing identifying.
          for (var i = 0; i < tiles; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: c.hair),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: SizedBox(
                        width: 72,
                        height: 92,
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                          child: IllustratedPerson(index: i + 1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final (w, h) in [(110.0, 16.0), (150.0, 11.0), (190.0, 11.0)]) ...[
                            Container(
                              width: w,
                              height: h,
                              decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(99)),
                            ),
                            const SizedBox(height: 10),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: c.hair),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: c.goldSoft, borderRadius: BorderRadius.circular(14)),
                      child: Center(child: BoltIcon(size: 22, color: c.gold)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('See who requested you', style: t.titleMedium),
                          const SizedBox(height: 2),
                          Text('Accept them and start chatting with Vouby Peek.', style: t.bodySmall?.copyWith(color: c.muted)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                PillButton(
                  label: 'Unlock with Vouby Peek',
                  height: 50,
                  onTap: () => showPaywall(context, reason: PaywallReason.requests),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RequestTile extends ConsumerStatefulWidget {
  const _RequestTile({required this.request});
  final FollowRequest request;

  @override
  ConsumerState<_RequestTile> createState() => _RequestTileState();
}

class _RequestTileState extends ConsumerState<_RequestTile> {
  bool _busy = false;

  Future<void> _respond(bool accept) async {
    setState(() => _busy = true);
    accept ? Fx.instance.request() : Fx.instance.pass();
    try {
      await ref.read(backendProvider).respondToRequest(widget.request.id, accept: accept);
      ref.invalidate(incomingRequestsProvider);
      ref.invalidate(connectionsProvider);
      ref.invalidate(feedProvider);
      if (accept && mounted) {
        final me = await ref.read(myProfileProvider.future);
        if (mounted) await showMatch(context, me: me, them: widget.request.sender);
      }
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.code == AppErrorCode.subscriptionRequired) {
        showPaywall(context, reason: PaywallReason.requests);
      } else {
        showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final p = widget.request.sender;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: c.hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pressable(
            scale: 0.98,
            semanticLabel: 'View ${p.firstName}’s profile',
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileDetailScreen(profile: p))),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox(
                    width: 72,
                    height: 92,
                    child: ProfilePhoto(url: p.primaryPhoto, name: p.fullName, decodeWidth: 200),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(text: p.firstName),
                                  TextSpan(
                                    text: ' ${p.age}',
                                    style: TextStyle(fontWeight: FontWeight.w400, color: c.softText),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 20,
                                height: 26 / 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: c.ink,
                              ),
                            ),
                          ),
                          if (p.isVerified) ...[const SizedBox(width: 6), const VerifiedBadge(size: 17)],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${p.city}, ${_ago(widget.request.createdAt)}',
                        style: TextStyle(fontSize: 14, height: 20 / 14, color: c.muted),
                      ),
                      if (p.bio.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          p.bio,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, height: 21 / 15, color: c.ink2),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (widget.request.introText != null) ...[
            const SizedBox(height: 12),
            IntroQuote(
              question: promptById(widget.request.introPromptId ?? '')?.question,
              text: widget.request.introText!,
              label: '${p.firstName} replied to your prompt',
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Pressable(
                onTap: _busy ? null : () => _respond(false),
                semanticLabel: 'Decline ${p.firstName}',
                child: Container(
                  width: 52,
                  height: 48,
                  decoration: BoxDecoration(
                    color: c.paper,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: c.hair),
                  ),
                  alignment: Alignment.center,
                  child: VIcon(VIcons.close, size: 20, color: c.ink, stroke: 2.4),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PillButton(label: 'Accept and chat', height: 48, busy: _busy, onTap: () => _respond(true)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 7) return const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday - 1];
  return '${t.day}/${t.month}';
}

/// A prompt reply that came with a request (shown in Requests and at the top
/// of the chat it opened).
class IntroQuote extends StatelessWidget {
  const IntroQuote({super.key, required this.question, required this.text, required this.label, this.note});
  final String? question;
  final String text;
  final String label;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(18),
        border: Border(left: BorderSide(color: c.accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.accent),
          ),
          if (question != null) ...[const SizedBox(height: 4), Text(question!, style: TextStyle(fontSize: 13, color: c.muted))],
          const SizedBox(height: 4),
          Text('“$text”', style: TextStyle(fontSize: 15.5, height: 1.35, color: c.ink)),
          if (note != null) ...[const SizedBox(height: 6), Text(note!, style: TextStyle(fontSize: 12, color: c.muted))],
        ],
      ),
    );
  }
}
