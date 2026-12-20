import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../core/config.dart';
import '../models/plans.dart';
import 'backend.dart';
import 'demo_backend.dart';

abstract class PurchasesService {
  Future<void> identify(String userId);
  Future<bool> isPlanActive();

  /// Localised store price, e.g. "₹79.00".
  Future<String> priceLabel();

  /// Returns true when the Vouby Peek entitlement is active afterwards.
  /// Returns false if the user cancelled.
  Future<bool> purchasePeek();
  Future<bool> restore();

  /// Store price for a plan, e.g. "₹149".
  Future<String> priceLabelFor(PlanTier tier);

  /// Buys Vouby Peek or Vouby Spotlight. Returns true when the plan is active afterwards, false if cancelled.
  Future<bool> purchasePlan(PlanTier tier);
}

/// RevenueCat + Google Play Billing. Google Play's sheet offers UPI / Google Pay
/// natively for INR, so no separate payment integration is needed.
class RevenueCatPurchases implements PurchasesService {
  bool _configured = false;

  @override
  Future<void> identify(String userId) async {
    if (!_configured) {
      await Purchases.configure(PurchasesConfiguration(AppConfig.revenueCatAndroidKey)..appUserID = userId);
      _configured = true;
    } else {
      await Purchases.logIn(userId);
    }
  }

  bool _active(CustomerInfo info) {
    final active = info.entitlements.active;
    return active.containsKey(AppConfig.entitlementId) ||
        active.containsKey(peekEntitlement) ||
        active.containsKey(spotlightEntitlement);
  }

  @override
  Future<bool> isPlanActive() async => _active(await Purchases.getCustomerInfo());

  Future<Package?> _package([String? productId]) async {
    final offerings = await Purchases.getOfferings();
    final packages = [...?offerings.current?.availablePackages, for (final o in offerings.all.values) ...o.availablePackages];
    for (final p in packages) {
      // Play subscription ids surface as "<productId>:<basePlanId>".
      if (p.storeProduct.identifier.split(':').first == (productId ?? AppConfig.productId)) return p;
    }
    return null;
  }

  /// Peek falls back to the original ₹79 product (entitlement `fast_track`, kept so existing subscribers stay active) while the new one isn't set up in the store yet.
  Future<Package?> _planPackage(PlanTier tier) async {
    if (tier == PlanTier.spotlight) return _package(spotlightProductId);
    return await _package(peekProductId) ?? await _package();
  }

  @override
  Future<String> priceLabel() async => (await _package())?.storeProduct.priceString ?? '₹79';

  @override
  Future<bool> purchasePeek() async {
    final pkg = await _package();
    if (pkg == null) throw StateError('Vouby Peek pass is not available right now.');
    // No free trial: always buy the plain base plan, never an offer phase
    // (RevenueCat's default option would pick the longest free trial).
    final basePlan = pkg.storeProduct.subscriptionOptions?.where((o) => o.isBasePlan).firstOrNull;
    try {
      final result = await Purchases.purchase(
        basePlan != null ? PurchaseParams.subscriptionOption(basePlan) : PurchaseParams.package(pkg),
      );
      return _active(result.customerInfo);
    } on PlatformException catch (e) {
      if (PurchasesErrorHelper.getErrorCode(e) == PurchasesErrorCode.purchaseCancelledError) return false;
      rethrow;
    }
  }

  @override
  Future<bool> restore() async => _active(await Purchases.restorePurchases());

  @override
  Future<String> priceLabelFor(PlanTier tier) async {
    final fallback = tier == PlanTier.spotlight ? '₹$spotlightMonthlyRupees' : '₹$peekMonthlyRupees';
    try {
      return (await _planPackage(tier))?.storeProduct.priceString ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  @override
  Future<bool> purchasePlan(PlanTier tier) async {
    final pkg = await _planPackage(tier);
    if (pkg == null) throw StateError('${tier.label} is not available right now.');
    final basePlan = pkg.storeProduct.subscriptionOptions?.where((o) => o.isBasePlan).firstOrNull;
    // Peek -> Spotlight is a Google Play subscription replacement: Play credits the unused Peek time, so one subscription
    // continues (no second active plan) and renews at the full Spotlight price.
    StoreProductChangeInfo? change;
    if (tier == PlanTier.spotlight) {
      final owned = (await Purchases.getCustomerInfo()).activeSubscriptions.where((id) {
        final base = id.split(':').first;
        return base == peekProductId || base == AppConfig.productId;
      }).firstOrNull;
      if (owned != null) change = StoreProductChangeInfo(owned, replacementMode: StoreReplacementMode.withTimeProration);
    }
    try {
      final result = await Purchases.purchase(
        basePlan != null
            ? PurchaseParams.subscriptionOption(basePlan, productChangeInfo: change)
            : PurchaseParams.package(pkg, productChangeInfo: change),
      );
      return _active(result.customerInfo);
    } on PlatformException catch (e) {
      if (PurchasesErrorHelper.getErrorCode(e) == PurchasesErrorCode.purchaseCancelledError) return false;
      rethrow;
    }
  }
}

class DemoPurchases implements PurchasesService {
  DemoPurchases(this._backend);
  final DemoBackend _backend;

  @override
  Future<void> identify(String userId) async {}

  @override
  Future<bool> isPlanActive() async => _backend.premium;

  @override
  Future<String> priceLabel() async => '₹79';

  @override
  Future<bool> purchasePeek() async {
    await Future.delayed(const Duration(milliseconds: 1200));
    _backend.setPremium(true);
    return true;
  }

  @override
  Future<bool> restore() async => _backend.premium;

  @override
  Future<String> priceLabelFor(PlanTier tier) async =>
      tier == PlanTier.spotlight ? '₹$spotlightMonthlyRupees' : '₹$peekMonthlyRupees';

  @override
  Future<bool> purchasePlan(PlanTier tier) async {
    await Future.delayed(const Duration(milliseconds: 1200));
    _backend.demoUseSpotlightPlan(tier == PlanTier.spotlight);
    _backend.setPremium(true);
    return true;
  }
}

/// Used while Google Play billing isn't set up (no RevenueCat key in the build):
/// a "purchase" asks the server for a demo plan, which only works while the
/// server's demo-payment window is open. Nothing is charged, and the app can't
/// grant itself access: the server decides.
class ServerDemoPurchases implements PurchasesService {
  ServerDemoPurchases(this._backend);
  final FinderBackend _backend;

  @override
  Future<void> identify(String userId) async {}

  @override
  Future<bool> isPlanActive() async => false; // the server's access status is the source of truth

  @override
  Future<String> priceLabel() async => '₹79';

  @override
  Future<bool> purchasePeek() async {
    await _backend.demoActivatePlan();
    return _backend.serverPremium();
  }

  @override
  Future<bool> restore() async => _backend.serverPremium();

  @override
  Future<String> priceLabelFor(PlanTier tier) async =>
      tier == PlanTier.spotlight ? '₹$spotlightMonthlyRupees' : '₹$peekMonthlyRupees';

  /// Closed testing: the server activates the chosen plan for 30 days (demo window only, nothing charged).
  @override
  Future<bool> purchasePlan(PlanTier tier) async {
    await _backend.demoActivatePlan(tier);
    return _backend.serverPremium();
  }
}
