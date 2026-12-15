import 'package:finder_app/core/errors.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/plans/feature_gate.dart';
import 'package:finder_app/models/plans.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('limits come from the server row; no swipe count means unlimited', () {
    final free = PlanLimits.fromJson({
      'tier': 'free',
      'swipes_left': 25,
      'rewinds_left': 3,
      'rewinds_limit': 3,
      'spotlights_left': 0,
      'notes_left': 0,
      'incognito': false,
    });
    expect(free.tier, PlanTier.free);
    expect(free.unlimitedSwipes, isFalse);
    final peek = PlanLimits.fromJson({'tier': 'peek', 'swipes_left': null, 'rewinds_left': 15, 'rewinds_limit': 15});
    expect(peek.unlimitedSwipes, isTrue);
    expect(peek.outOfSwipes, isFalse);
  });

  test('Spotlight is hidden until a district is live; incognito and counts are for the Spotlight plan only', () {
    const off = FeatureGate();
    expect(off.showDistrictSpotlight, isFalse);
    expect(off.showIncognito, isFalse);
    expect(off.canSeeViewers, isFalse);

    final peek = FeatureGate(limits: const PlanLimits(tier: PlanTier.peek, swipesLeft: null, spotlightsLeft: 2));
    expect(peek.canSeeViewers, isTrue);
    expect(peek.canSeeViewCounts, isFalse);
    expect(peek.showIncognito, isFalse);

    final spot = FeatureGate(
      limits: const PlanLimits(tier: PlanTier.spotlight, swipesLeft: null, spotlightsLeft: 4),
      spotlight: const SpotlightStatus(tier: PlanTier.spotlight, liveDistricts: ['Kochi'], monthlyLimit: 4),
    );
    expect(spot.showIncognito, isTrue);
    expect(spot.canSeeViewCounts, isTrue);
    expect(spot.showDistrictSpotlight, isTrue);
    expect(spot.canStartSpotlight, isTrue);
  });

  test('demo: Free stops at 25 swipes, a rewind brings the last pass back, Incognito is Spotlight-only', () async {
    final backend = DemoBackend();
    await backend.verifyOtp(OtpChannel.email, 'asha@example.com', '123456');
    final feed = await backend.fetchFeed();
    expect(feed.length, greaterThan(2));
    expect((await backend.planLimits()).tier, PlanTier.free);

    await backend.swipe(feed.first.id, follow: false);
    expect(await backend.rewindLastPass(), feed.first.id);
    expect((await backend.planLimits()).rewindsLeft, 2);

    for (var i = 0; i < freeSwipesPerDay - 1; i++) {
      await backend.swipe(feed[i % feed.length].id, follow: false);
    }
    await expectLater(
      backend.swipe(feed.first.id, follow: false),
      throwsA(isA<AppException>().having((e) => e.code, 'code', AppErrorCode.limitReached)),
    );
    await expectLater(backend.setIncognito(true), throwsA(isA<AppException>()));
    expect((await backend.profileViewers()).every((v) => v.preview && v.id.isEmpty), isTrue);

    backend.demoUseSpotlightPlan(true);
    backend.setPremium(true);
    final spot = await backend.planLimits();
    expect(spot.tier, PlanTier.spotlight);
    expect(spot.unlimitedSwipes, isTrue);
    await backend.setIncognito(true);
    expect((await backend.planLimits()).incognito, isTrue);
    expect(await backend.profileViewers(), isNotEmpty);
  });
}
