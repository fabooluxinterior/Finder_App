/// The three plans. Peek and Spotlight are paid; a 7-day trial counts as Peek.
/// The server decides the tier and every limit; the app only reflects it.
enum PlanTier {
  free,
  peek,
  spotlight;

  static PlanTier fromWire(String? v) => switch (v) {
    'spotlight' => PlanTier.spotlight,
    'peek' => PlanTier.peek,
    _ => PlanTier.free,
  };

  bool get isPaid => this != PlanTier.free;
  bool get isSpotlight => this == PlanTier.spotlight;

  String get label => switch (this) {
    PlanTier.free => 'Free',
    PlanTier.peek => 'Vouby Peek',
    PlanTier.spotlight => 'Vouby Spotlight',
  };
}

/// Prices come from the plan spec; Google Play charges the real amount.
const peekMonthlyRupees = 79;
const spotlightMonthlyRupees = 149;

/// Product ids and RevenueCat entitlements for the two plans.
const peekProductId = 'vouby_peek_79';
const spotlightProductId = 'vouby_spotlight_149';
const peekEntitlement = 'peek';
const spotlightEntitlement = 'spotlight';

/// What an upgrade from Vouby Peek to Vouby Spotlight costs, worked out by the server from stored prices and recorded
/// payments (public.plan_upgrade_quote). The app only shows it; it never calculates the amount itself.
class UpgradeQuote {
  const UpgradeQuote({
    this.currentTier = 'none',
    this.targetPrice = spotlightMonthlyRupees,
    this.eligiblePaid = 0,
    double? upgradeAmount,
    double? renewalAmount,
    this.canUpgrade = false,
    this.reason,
    this.planEndsAt,
  }) : upgradeAmount = upgradeAmount ?? (targetPrice - eligiblePaid),
       renewalAmount = renewalAmount ?? targetPrice;

  /// 'none' (no paid plan), 'peek' or 'spotlight'.
  final String currentTier;
  final num targetPrice;
  final num eligiblePaid;
  final num upgradeAmount;

  /// What the next monthly renewal costs: always the full Spotlight price, never the upgrade difference.
  final num renewalAmount;
  final bool canUpgrade;

  /// 'NO_PLAN' or 'ALREADY_SPOTLIGHT' when [canUpgrade] is false.
  final String? reason;
  final DateTime? planEndsAt;

  factory UpgradeQuote.fromJson(Map<String, dynamic> m) => UpgradeQuote(
    currentTier: (m['current_tier'] as String?) ?? 'none',
    targetPrice: (m['target_price'] as num?) ?? spotlightMonthlyRupees,
    eligiblePaid: (m['eligible_paid'] as num?) ?? 0,
    upgradeAmount: (m['upgrade_amount'] as num?)?.toDouble(),
    renewalAmount: (m['renewal_amount'] as num?)?.toDouble(),
    canUpgrade: (m['can_upgrade'] as bool?) ?? false,
    reason: m['reason'] as String?,
    planEndsAt: DateTime.tryParse((m['plan_ends_at'] as String?) ?? '')?.toLocal(),
  );
}

/// "₹70" or "₹70.50": whole rupees without decimals.
String rupees(num v) => v == v.roundToDouble() ? '₹${v.round()}' : '₹${v.toStringAsFixed(2)}';

/// Free swipes a day (the server enforces it).
const freeSwipesPerDay = 25;

/// What is left today, this week and this month (public.my_limits).
class PlanLimits {
  const PlanLimits({
    this.tier = PlanTier.free,
    this.swipesLeft = freeSwipesPerDay,
    this.rewindsLeft = 3,
    this.rewindsLimit = 3,
    this.spotlightsLeft = 0,
    this.notesLeft = 0,
    this.incognito = false,
  });

  final PlanTier tier;

  /// Null means unlimited.
  final int? swipesLeft;
  final int rewindsLeft;
  final int rewindsLimit;
  final int spotlightsLeft;
  final int notesLeft;
  final bool incognito;

  bool get unlimitedSwipes => swipesLeft == null;
  bool get outOfSwipes => swipesLeft != null && swipesLeft! <= 0;

  factory PlanLimits.fromJson(Map<String, dynamic> m) => PlanLimits(
    tier: PlanTier.fromWire(m['tier'] as String?),
    swipesLeft: (m['swipes_left'] as num?)?.toInt(),
    rewindsLeft: (m['rewinds_left'] as num?)?.toInt() ?? 0,
    rewindsLimit: (m['rewinds_limit'] as num?)?.toInt() ?? 0,
    spotlightsLeft: (m['spotlights_left'] as num?)?.toInt() ?? 0,
    notesLeft: (m['notes_left'] as num?)?.toInt() ?? 0,
    incognito: (m['incognito'] as bool?) ?? false,
  );

  PlanLimits copyWith({int? swipesLeft, int? rewindsLeft, bool? incognito, bool clearSwipes = false}) => PlanLimits(
    tier: tier,
    swipesLeft: clearSwipes ? null : (swipesLeft ?? this.swipesLeft),
    rewindsLeft: rewindsLeft ?? this.rewindsLeft,
    rewindsLimit: rewindsLimit,
    spotlightsLeft: spotlightsLeft,
    notesLeft: notesLeft,
    incognito: incognito ?? this.incognito,
  );
}

/// District Spotlight: which districts are live (100 active users), and the user's own quota.
class SpotlightStatus {
  const SpotlightStatus({
    this.tier = PlanTier.free,
    this.liveDistricts = const [],
    this.used = 0,
    this.monthlyLimit = 0,
    this.activeDistrict,
    this.activeUntil,
  });

  final PlanTier tier;

  /// Display names of the districts that have reached 100 active users.
  final List<String> liveDistricts;
  final int used;
  final int monthlyLimit;
  final String? activeDistrict;
  final DateTime? activeUntil;

  /// Nothing about Spotlight is shown until at least one district is live.
  bool get available => liveDistricts.isNotEmpty;
  int get left => (monthlyLimit - used).clamp(0, 99);
  bool isActive(DateTime now) => activeUntil != null && activeUntil!.isAfter(now);

  factory SpotlightStatus.fromJson(Map<String, dynamic> m) => SpotlightStatus(
    tier: PlanTier.fromWire(m['tier'] as String?),
    liveDistricts: ((m['live_districts'] as List?) ?? const []).cast<String>(),
    used: (m['used'] as num?)?.toInt() ?? 0,
    monthlyLimit: (m['monthly_limit'] as num?)?.toInt() ?? 0,
    activeDistrict: m['active_district'] as String?,
    activeUntil: DateTime.tryParse(m['active_until'] as String? ?? '')?.toLocal(),
  );
}

/// Someone who opened your profile.
class ProfileViewer {
  const ProfileViewer({
    required this.id,
    required this.name,
    required this.age,
    required this.city,
    required this.photoUrl,
    required this.verified,
    required this.viewCount,
    required this.lastViewedAt,
    this.occupation = '',
    this.preview = false,
  });

  /// Empty on a Free preview: the server withholds the id, so that profile cannot be opened or requested.
  final String id;
  final String occupation;

  /// Free: shown blurred, not openable (the plan button is the way forward).
  final bool preview;
  final String name;
  final int age;
  final String city;
  final String? photoUrl;
  final bool verified;

  /// Times they viewed you ("Viewed 3×"); only shown on Spotlight.
  final int viewCount;
  final DateTime lastViewedAt;

  factory ProfileViewer.fromRow(Map<String, dynamic> m, {required String Function(String) resolve}) {
    final photo = m['primary_photo'] as String?;
    return ProfileViewer(
      id: (m['viewer_id'] as String?) ?? '',
      occupation: (m['occupation'] as String?) ?? '',
      preview: (m['is_preview'] as bool?) ?? false,
      name: m['full_name'] as String,
      age: (m['age'] as num).toInt(),
      city: (m['city'] as String?) ?? '',
      photoUrl: photo == null ? null : resolve(photo),
      verified: (m['is_verified'] as bool?) ?? false,
      viewCount: (m['view_count'] as num?)?.toInt() ?? 1,
      lastViewedAt: DateTime.parse(m['last_viewed_at'] as String).toLocal(),
    );
  }
}

/// "5 min ago", "3 h ago", "2 d ago".
String agoLabel(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}
