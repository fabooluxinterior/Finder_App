import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/plans.dart';
import '../../providers.dart';

/// What the person may use, from the server's own answer (plan tier and limits). The RevenueCat entitlements `peek`
/// and `spotlight` reach the server through the webhook, so there is one source of truth and no way for the app to
/// disagree with it. Every limit is enforced again on the server.
class FeatureGate {
  const FeatureGate({this.limits = const PlanLimits(), this.spotlight = const SpotlightStatus(), this.viewerCount = 0});

  final PlanLimits limits;
  final SpotlightStatus spotlight;
  final int viewerCount;

  PlanTier get tier => limits.tier;

  bool get hasPeek => tier.isPaid;
  bool get hasSpotlightPlan => tier == PlanTier.spotlight;

  /// Unlimited swipes.
  bool get unlimitedSwipes => limits.unlimitedSwipes;

  /// The full likes list with accept and decline.
  bool get canSeeLikes => hasPeek;

  /// The list of people who viewed you (24 hours on Peek, all time on Spotlight).
  bool get canSeeViewers => hasPeek;

  /// "Viewed 3×" and the all-time list.
  bool get canSeeViewCounts => hasSpotlightPlan;

  bool get canRewind => limits.rewindsLeft > 0;

  /// Incognito is only for Spotlight users; everyone else never sees the control.
  bool get showIncognito => hasSpotlightPlan;

  /// District Spotlight appears only once at least one district has 100 active users.
  bool get showDistrictSpotlight => spotlight.available;
  bool get canStartSpotlight => hasPeek && spotlight.left > 0;
}

final featureGateProvider = FutureProvider<FeatureGate>((ref) async {
  final uid = ref.watch(authUserProvider).value;
  if (uid == null) return const FeatureGate();
  ref.watch(socialTickProvider);
  ref.watch(premiumProvider);
  final backend = ref.watch(backendProvider);
  try {
    final results = await Future.wait([
      backend.planLimits(),
      backend.spotlightStatus().catchError((_) => const SpotlightStatus()),
      backend.viewerCount().catchError((_) => 0),
    ]);
    return FeatureGate(
      limits: results[0] as PlanLimits,
      spotlight: results[1] as SpotlightStatus,
      viewerCount: results[2] as int,
    );
  } catch (_) {
    return const FeatureGate();
  }
});

/// Who viewed you. Empty on Free (the app shows only the count).
final profileViewersProvider = FutureProvider.autoDispose<List<ProfileViewer>>((ref) async {
  ref.watch(socialTickProvider);
  ref.watch(premiumProvider);
  return ref.watch(backendProvider).profileViewers();
});

FeatureGate featureGate(WidgetRef ref) => ref.watch(featureGateProvider).value ?? const FeatureGate();
