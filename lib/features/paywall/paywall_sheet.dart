import 'dart:async';

import '../../core/errors.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';

import '../../core/config.dart';
import '../../core/feedback.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/access.dart';
import '../../models/plans.dart';
import '../plans/feature_gate.dart';
import '../../providers.dart';

/// What upgrading Peek -> Spotlight costs (the server works it out). Falls back to "no upgrade" if it can't be read.
final upgradeQuoteProvider = FutureProvider.autoDispose<UpgradeQuote>((ref) async {
  try {
    return await ref.watch(backendProvider).upgradeQuote();
  } catch (_) {
    return const UpgradeQuote();
  }
});

final _priceProvider = FutureProvider.family<String, PlanTier>((ref, tier) => ref.watch(purchasesProvider).priceLabelFor(tier));

enum PaywallReason { general, requests, messaging, viewers, rewind, swipes, incognito, spotlight }

/// Plans sheet (Vouby Peek and Vouby Spotlight). Springs up, drags down, leaves the screen behind it visible.
/// The 7-day free trial is separate: the server starts it when a new account finishes setup, no card needed, and it
/// gives Peek features only. Buying here is always the plain monthly base plan, and only after the user confirms in
/// Google Play. Returns true if a plan is active afterwards.
Future<bool> showPaywall(BuildContext context, {PaywallReason reason = PaywallReason.general}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    sheetAnimationStyle: AnimationStyle(
      duration: Motion.of(context, Motion.sheet),
      reverseDuration: Motion.of(context, Motion.medium),
      curve: Motion.drawer,
    ),
    builder: (_) => _PaywallSheet(reason: reason),
  );
  return result ?? false;
}

class _PaywallSheet extends ConsumerStatefulWidget {
  const _PaywallSheet({required this.reason});
  final PaywallReason reason;

  @override
  ConsumerState<_PaywallSheet> createState() => _PaywallSheetState();
}

class _PaywallSheetState extends ConsumerState<_PaywallSheet> {
  bool _busy = false;

  /// Set once a purchase (or restore) went through: the sheet swaps to a short "plan is active" animation, then closes.
  PlanTier? _activated;

  /// The upgrade screen (Peek -> Spotlight) is showing instead of the plan cards.
  bool _upgrading = false;

  /// Which plan's perk list is open. Both start closed; a tap opens one, a second tap closes it.
  PlanTier? _open;
  late PlanTier _selected =
      widget.reason == PaywallReason.incognito ||
          widget.reason == PaywallReason.viewers && ref.read(featureGateProvider).value?.tier == PlanTier.peek
      ? PlanTier.spotlight
      : PlanTier.peek;

  /// The server learns the new plan from RevenueCat a moment after the purchase; refresh a few times.
  void _refreshPlan() {
    ref.invalidate(featureGateProvider);
    ref.invalidate(accessStatusProvider);
    ref.invalidate(profileViewersProvider);
    ref.invalidate(upgradeQuoteProvider);
    for (final s in const [3, 8]) {
      Future.delayed(Duration(seconds: s), () {
        try {
          ref.invalidate(featureGateProvider);
          ref.invalidate(accessStatusProvider);
        } catch (_) {}
      });
    }
  }

  /// " until 12 Jan 2027" or nothing when the end date isn't known.
  String _until(BuildContext context, DateTime? end) =>
      end == null ? '' : ' until ${MaterialLocalizations.of(context).formatMediumDate(end)}';

  Future<void> _buy({bool restore = false}) async {
    setState(() => _busy = true);
    try {
      final notifier = ref.read(premiumProvider.notifier);
      if (_upgrading) _selected = PlanTier.spotlight;
      final ok = restore ? await notifier.restore() : await notifier.purchasePlan(_selected);
      if (!mounted) return;
      if (ok) {
        Fx.instance.unlock();
        _refreshPlan();
        // Keep the sheet open for a moment so the unlock animation is actually seen, then close it.
        final nav = Navigator.of(context);
        final messenger = context;
        setState(() => _activated = restore ? ref.read(featureGateProvider).value?.tier ?? _selected : _selected);
        await Future<void>.delayed(const Duration(milliseconds: 1900));
        if (!mounted) return;
        nav.pop(true);
        if (messenger.mounted) {
          showSnack(messenger, '${restore ? 'Your plan' : _selected.label} is active', icon: PhosphorIconsFill.lightning);
        }
      } else if (restore) {
        showSnack(context, 'No active subscription found on this Google account.');
      }
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e), icon: PhosphorIconsFill.warningCircle);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final gate = featureGate(ref);
    final access = ref.watch(accessStatusProvider).value;
    final demoPayments = ref.watch(paymentsModeProvider).value == 'demo';
    final peekPrice = ref.watch(_priceProvider(PlanTier.peek)).value ?? '₹$peekMonthlyRupees';
    final spotlightPrice = ref.watch(_priceProvider(PlanTier.spotlight)).value ?? '₹$spotlightMonthlyRupees';
    final price = _selected == PlanTier.spotlight ? spotlightPrice : peekPrice;
    final district = gate.showDistrictSpotlight;
    final owned = gate.tier;

    final done = _activated;
    if (done != null) return _Activated(tier: done);

    // Paid Peek (not just the trial) is what can be upgraded; the server says so, from its own records.
    final quote = ref.watch(upgradeQuoteProvider).value;
    final paidTier = quote?.currentTier ?? 'none';
    final canUpgrade = quote?.canUpgrade ?? false;
    if (_upgrading && quote != null && canUpgrade) {
      return _UpgradeView(
        quote: quote,
        live: !demoPayments && !AppConfig.isDemo,
        busy: _busy,
        onBack: () => setState(() => _upgrading = false),
        onUpgrade: _buy,
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 18 + MediaQuery.paddingOf(context).bottom * 0.5),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(36)),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 5,
                decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(9)),
              ),
            ),
            const SizedBox(height: 16),
            if (access != null && (access.inTrial || (access.trialUsed && !access.hasChatAccess))) ...[
              _TrialNote(access: access),
              const SizedBox(height: 12),
            ],
            _PlanCard(
              tier: PlanTier.peek,
              price: peekPrice,
              summary: 'Know who’s interested',
              owned: owned == PlanTier.peek,
              selected: _selected == PlanTier.peek,
              expanded: _open == PlanTier.peek,
              onTap: () => setState(() {
                _selected = PlanTier.peek;
                _open = _open == PlanTier.peek ? null : PlanTier.peek;
              }),
              perks: [
                const _PerkLine(PhosphorIconsBold.infinity, 'Unlimited swipes'),
                const _PerkLine(PhosphorIconsBold.heart, 'Full likes list with accept and decline'),
                const _PerkLine(PhosphorIconsBold.arrowCounterClockwise, '15 rewinds a month'),
                const _PerkLine(PhosphorIconsBold.eye, 'Who viewed you, last 24 hours, with one-tap Send Request'),
                if (district) const _PerkLine(PhosphorIconsBold.mapPinArea, '2 District Spotlights a month (30 minutes each)'),
                const _PerkLine(PhosphorIconsBold.notePencil, '1 intro note a week'),
              ],
            ),
            const SizedBox(height: 10),
            _PlanCard(
              tier: PlanTier.spotlight,
              price: spotlightPrice,
              summary: 'Stand out, go unseen',
              owned: owned == PlanTier.spotlight,
              selected: _selected == PlanTier.spotlight,
              expanded: _open == PlanTier.spotlight,
              onTap: () => setState(() {
                _selected = PlanTier.spotlight;
                _open = _open == PlanTier.spotlight ? null : PlanTier.spotlight;
              }),
              perks: [
                const _PerkLine(PhosphorIconsBold.plus, 'Everything in Peek', gold: true),
                const _PerkLine(PhosphorIconsBold.eye, 'All-time viewers with a repeat count (“Viewed 3×”)', gold: true),
                const _PerkLine(PhosphorIconsBold.arrowCounterClockwise, '50 rewinds a month', gold: true),
                if (district) const _PerkLine(PhosphorIconsBold.mapPinArea, '4 District Spotlights a month', gold: true),
                const _PerkLine(PhosphorIconsBold.notePencil, '1 intro note a week', gold: true),
                const _PerkLine(PhosphorIconsBold.ghost, 'Incognito browsing: your views aren’t recorded', gold: true),
              ],
            ),
            const SizedBox(height: 16),
            if (paidTier == 'spotlight')
              _ActiveNote(
                text: _selected == PlanTier.peek
                    ? 'You’re on Vouby Spotlight, which includes everything in Peek.'
                    : 'Vouby Spotlight is active${_until(context, quote?.planEndsAt)}.',
              )
            else if (paidTier == 'peek' && _selected == PlanTier.peek)
              _ActiveNote(text: 'Vouby Peek is active${_until(context, quote?.planEndsAt)}.')
            else if (canUpgrade && _selected == PlanTier.spotlight)
              PillButton(label: 'Upgrade to Spotlight', busy: _busy, onTap: () => setState(() => _upgrading = true))
            else
              PillButton(
                label: demoPayments ? 'Activate ${_selected.label} (demo)' : 'Continue with Google Play',
                busy: _busy,
                onTap: owned == _selected ? null : () => _buy(),
              ),
            const SizedBox(height: 10),
            Text(
              AppConfig.isDemo
                  ? 'Demo mode: no payment is taken.'
                  : demoPayments
                  ? 'Closed testing: this turns on a demo plan for 30 days. No payment is taken.'
                  : '${_selected.label} · $price a month. Cancel anytime. You pay only after confirming in Google Play.',
              textAlign: TextAlign.center,
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            TextButton(
              onPressed: _busy ? null : () => _buy(restore: true),
              child: Text('Restore purchase', style: t.labelMedium?.copyWith(color: c.ink2)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Per-day price from the store's label, only when it's a plain rupee amount
/// (e.g. "₹79" -> "₹2.63"); otherwise null so no comparison is shown.
String? perDayFromLabel(String label) {
  final m = RegExp(r'^₹\s?(\d+(?:\.\d{1,2})?)$').firstMatch(label.replaceAll(',', '').trim());
  if (m == null) return null;
  final monthly = double.parse(m.group(1)!);
  if (monthly <= 0) return null;
  return '₹${(monthly / 30).toStringAsFixed(2)}';
}

class _TrialNote extends StatelessWidget {
  const _TrialNote({required this.access});
  final AccessStatus access;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final now = DateTime.now();
    final end = access.trialEndsAt;
    final text = access.inTrial
        ? 'Your 7-day free trial is active: ${access.daysLeft(now)} ${access.daysLeft(now) == 1 ? 'day' : 'days'} left'
              '${end == null ? '' : ' (ends ${MaterialLocalizations.of(context).formatMediumDate(end)})'}. '
              'It includes Peek features. Nothing is charged when it ends.'
        : 'Your free trial has ended. Your matches and messages are saved and come back as soon as you pick a plan.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.goldSoft, borderRadius: BorderRadius.circular(16)),
      child: Text(text, style: TextStyle(fontSize: 13.5, height: 1.35, color: c.goldTitle)),
    );
  }
}

/// A slim plan card. The arrow turns and the details open below it (no pop-up).
class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.tier,
    required this.price,
    required this.summary,
    required this.selected,
    required this.owned,
    required this.onTap,
    required this.expanded,
    required this.perks,
  });
  final PlanTier tier;
  final String price;
  final String summary;
  final bool selected;
  final bool owned;
  final VoidCallback onTap;
  final bool expanded;
  final List<Widget> perks;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final tint = tier == PlanTier.spotlight ? c.gold : c.accent;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      button: true,
      selected: selected,
      label: '${tier.label}, $price a month. ${expanded ? 'Details open.' : 'Tap for details.'}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: reduce ? Duration.zero : Motion.medium,
          curve: Motion.easeOut,
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(28),
            // Peek is orange, Spotlight is gold; the picked plan's border is solid and glows softly.
            border: Border.all(color: tint.withValues(alpha: selected ? 1 : 0.45), width: 1.5),
            boxShadow: selected
                ? [BoxShadow(color: tint.withValues(alpha: 0.22), blurRadius: 14, offset: const Offset(0, 3))]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _PlanTile(tier: tier),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tier.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          owned ? 'Active' : summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: owned
                              ? t.bodySmall?.copyWith(color: tint, fontWeight: FontWeight.w700)
                              : t.bodySmall?.copyWith(color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: price, style: t.titleLarge),
                        TextSpan(
                          text: '/mo',
                          style: t.bodySmall?.copyWith(color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: reduce ? Duration.zero : Motion.medium,
                    curve: Motion.easeOut,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(PhosphorIconsRegular.caretDown, size: 18, color: c.muted),
                    ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: reduce ? Duration.zero : Motion.medium,
                curve: Motion.easeOut,
                alignment: Alignment.topCenter,
                child: expanded
                    ? Padding(
                        padding: const EdgeInsets.only(top: 6, right: 4),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: perks),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Leading bolt tile: solid orange for Peek, gold gradient for Spotlight.
class _PlanTile extends StatelessWidget {
  const _PlanTile({required this.tier});
  final PlanTier tier;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final gold = tier == PlanTier.spotlight;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: gold ? null : c.accent,
        gradient: gold
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFEBCB85), Color(0xFFC09A52)],
              )
            : null,
        borderRadius: BorderRadius.circular(13),
      ),
      alignment: Alignment.center,
      child: Icon(PhosphorIconsFill.lightning, size: 22, color: gold ? const Color(0xFF2B1F08) : Colors.white),
    );
  }
}

class _PerkLine extends StatelessWidget {
  const _PerkLine(this.icon, this.text, {this.gold = false});
  final IconData icon;
  final String text;

  /// Spotlight perks use gold tiles; Peek perks use the accent.
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(color: gold ? c.goldSoft : c.accentSoft, borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, color: gold ? c.gold : c.accent, size: 15),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(text, style: t.bodySmall?.copyWith(color: c.ink2)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown inside the sheet right after a plan is activated: a lightning badge that springs in with a soft ring,
/// the plan name and what just opened up. Plays for about two seconds, then the sheet closes.
class _Activated extends StatelessWidget {
  const _Activated({required this.tier});
  final PlanTier tier;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final spot = tier == PlanTier.spotlight;
    final lines = spot
        ? const ['All-time viewers', 'Incognito', '50 rewinds', '4 Spotlights']
        : const ['Unlimited swipes', 'Likes list', 'Viewers (24 h)', '15 rewinds'];
    return Container(
      key: const Key('plan-activated'),
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: EdgeInsets.fromLTRB(22, 36, 22, 30 + MediaQuery.paddingOf(context).bottom * 0.5),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(36)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Motion.of(context, const Duration(milliseconds: 900)),
            curve: Curves.easeOutBack,
            builder: (_, v, _) {
              final ring = Curves.easeOut.transform(v.clamp(0.0, 1.0));
              return SizedBox(
                width: 132,
                height: 132,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: (1 - ring).clamp(0.0, 1.0),
                      child: Container(
                        width: 84 + 48 * ring,
                        height: 84 + 48 * ring,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: c.accent, width: 3),
                        ),
                      ),
                    ),
                    Transform.scale(
                      scale: v.clamp(0.0, 1.3),
                      child: Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.accent,
                          boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.4), blurRadius: 28 * v, spreadRadius: 2)],
                        ),
                        child: const Icon(PhosphorIconsFill.lightning, color: Colors.white, size: 42),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            '${tier.label} is active',
            textAlign: TextAlign.center,
            style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text('Your features are unlocked.', style: t.bodyMedium?.copyWith(color: c.muted)),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final l in lines)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    l,
                    style: t.labelMedium?.copyWith(color: c.accent, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Replaces the buy button when the selected plan is already running (no second purchase is offered).
class _ActiveNote extends StatelessWidget {
  const _ActiveNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      key: const Key('plan-active-note'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: c.goldSoft, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          Icon(PhosphorIconsFill.checkCircle, color: c.gold, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: c.goldTitle),
            ),
          ),
        ],
      ),
    );
  }
}

/// Peek -> Spotlight: the plan, its price, what was already paid for Peek, what is due now, and what it costs every month
/// after. Every number comes from the server's quote.
class _UpgradeView extends StatelessWidget {
  const _UpgradeView({
    required this.quote,
    required this.live,
    required this.busy,
    required this.onBack,
    required this.onUpgrade,
  });
  final UpgradeQuote quote;
  final bool live;
  final bool busy;
  final VoidCallback onBack;
  final VoidCallback onUpgrade;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    Widget row(String label, String value, {bool strong = false, Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: (strong ? t.titleSmall : t.bodyMedium)?.copyWith(color: color ?? (strong ? c.ink : c.ink2)),
            ),
          ),
          Text(
            value,
            style: (strong ? t.titleMedium : t.bodyMedium)?.copyWith(color: color ?? c.ink, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
    return Container(
      key: const Key('plan-upgrade'),
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 18 + MediaQuery.paddingOf(context).bottom * 0.5),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(36)),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 5,
                decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(9)),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _PlanTile(tier: PlanTier.spotlight),
                const SizedBox(width: 12),
                Expanded(child: Text('Upgrade to Vouby Spotlight', style: t.titleMedium)),
              ],
            ),
            const SizedBox(height: 14),
            const _PerkLine(PhosphorIconsBold.plus, 'Everything in Peek', gold: true),
            const _PerkLine(PhosphorIconsBold.eye, 'All-time viewers with a repeat count', gold: true),
            const _PerkLine(PhosphorIconsBold.arrowCounterClockwise, '50 rewinds a month', gold: true),
            const _PerkLine(PhosphorIconsBold.ghost, 'Incognito browsing', gold: true),
            const SizedBox(height: 12),
            Divider(color: c.hair, height: 1),
            row('Vouby Spotlight', '${rupees(quote.targetPrice)} / month'),
            row('Already paid for Vouby Peek', '− ${rupees(quote.eligiblePaid)}', color: c.ok),
            Divider(color: c.hair, height: 1),
            row('Pay now', rupees(quote.upgradeAmount), strong: true),
            const SizedBox(height: 4),
            Text(
              'From your next renewal, Vouby Spotlight is ${rupees(quote.renewalAmount)} a month.'
              '${live ? ' Google Play shows the final amount before you confirm.' : ' Demo mode: no payment is taken.'}',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 14),
            PillButton(label: 'Upgrade to Spotlight', busy: busy, onTap: onUpgrade),
            TextButton(
              onPressed: busy ? null : onBack,
              child: Text('Back', style: t.labelMedium?.copyWith(color: c.ink2)),
            ),
          ],
        ),
      ),
    );
  }
}
