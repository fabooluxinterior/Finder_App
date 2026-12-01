/// Complimentary Premium (admin-granted). Kept apart from anything a person paid for.
enum PremiumDuration {
  threeMonths('3m', '3 months', 3),
  sixMonths('6m', '6 months', 6),
  oneYear('1y', '1 year', 12),
  lifetime('life', 'Lifetime', 0);

  const PremiumDuration(this.code, this.label, this.months);
  final String code;
  final String label;
  final int months;

  static PremiumDuration parse(String? s) =>
      PremiumDuration.values.firstWhere((d) => d.code == s, orElse: () => PremiumDuration.sixMonths);

  /// The calendar date a grant made at [from] would end (the server computes the real one). Null for lifetime.
  DateTime? endsFrom(DateTime from) => months == 0 ? null : addMonths(from, months);
}

/// Adds calendar months, clamping the day (31 Jan + 1 month = 28/29 Feb).
DateTime addMonths(DateTime d, int months) {
  final total = d.month - 1 + months;
  final y = d.year + total ~/ 12;
  final m = total % 12 + 1;
  final last = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, d.day > last ? last : d.day, d.hour, d.minute, d.second);
}

enum PremiumStatus {
  active('Active'),
  expiringSoon('Expiring soon'),
  lifetime('Lifetime'),
  expired('Expired'),
  revoked('Revoked');

  const PremiumStatus(this.label);
  final String label;

  bool get isLive => this == active || this == expiringSoon || this == lifetime;

  static PremiumStatus parse(String? s) => switch (s) {
    'soon' => expiringSoon,
    'life' => lifetime,
    'expired' => expired,
    'revoked' => revoked,
    _ => active,
  };
}

DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v as String)?.toLocal();

class PremiumOverview {
  const PremiumOverview({
    this.total = 0,
    this.active = 0,
    this.expired = 0,
    this.revoked = 0,
    this.lifetime = 0,
    this.expiringSoon = 0,
    this.recent = 0,
  });
  final int total, active, expired, revoked, lifetime, expiringSoon, recent;

  factory PremiumOverview.fromJson(Map<String, dynamic> j) => PremiumOverview(
    total: (j['total'] as num?)?.toInt() ?? 0,
    active: (j['active'] as num?)?.toInt() ?? 0,
    expired: (j['expired'] as num?)?.toInt() ?? 0,
    revoked: (j['revoked'] as num?)?.toInt() ?? 0,
    lifetime: (j['lifetime'] as num?)?.toInt() ?? 0,
    expiringSoon: (j['expiring_soon'] as num?)?.toInt() ?? 0,
    recent: (j['recent'] as num?)?.toInt() ?? 0,
  );
}

class PremiumMember {
  const PremiumMember({
    required this.userId,
    required this.name,
    this.phone,
    required this.duration,
    required this.status,
    required this.grantedAt,
    this.expiresAt,
    this.grantedBy,
  });
  final String userId, name;
  final String? phone, grantedBy;
  final PremiumDuration duration;
  final PremiumStatus status;
  final DateTime grantedAt;
  final DateTime? expiresAt;

  factory PremiumMember.fromJson(Map<String, dynamic> j) => PremiumMember(
    userId: j['user_id'] as String,
    name: (j['name'] as String?) ?? '',
    phone: j['phone_masked'] as String?,
    duration: PremiumDuration.parse(j['duration'] as String?),
    status: PremiumStatus.parse(j['status'] as String?),
    grantedAt: _date(j['granted_at']) ?? DateTime.now(),
    expiresAt: _date(j['expires_at']),
    grantedBy: j['granted_by_email'] as String?,
  );
}

class PremiumMemberPage {
  const PremiumMemberPage(this.rows, this.total);
  final List<PremiumMember> rows;
  final int total;
}

class PremiumEvent {
  const PremiumEvent({
    required this.at,
    required this.userId,
    required this.name,
    required this.event,
    required this.duration,
    this.expiresAt,
    this.actor,
    this.reason,
    this.previousStatus,
    this.newStatus,
  });
  final DateTime at;
  final String userId, name, event;
  final PremiumDuration duration;
  final DateTime? expiresAt;
  final String? actor, reason, previousStatus, newStatus;

  factory PremiumEvent.fromJson(Map<String, dynamic> j) => PremiumEvent(
    at: _date(j['at']) ?? DateTime.now(),
    userId: j['user_id'] as String,
    name: (j['name'] as String?) ?? '',
    event: j['event'] as String,
    duration: PremiumDuration.parse(j['duration'] as String?),
    expiresAt: _date(j['expires_at']),
    actor: j['actor_email'] as String?,
    reason: j['reason'] as String?,
    previousStatus: j['previous_status'] as String?,
    newStatus: j['new_status'] as String?,
  );
}

class PremiumCandidate {
  const PremiumCandidate({required this.userId, required this.name, this.city, this.hasActive = false});
  final String userId, name;
  final String? city;
  final bool hasActive;

  factory PremiumCandidate.fromJson(Map<String, dynamic> j) => PremiumCandidate(
    userId: j['user_id'] as String,
    name: (j['name'] as String?) ?? '',
    city: j['city'] as String?,
    hasActive: j['has_active'] == true,
  );
}

class PremiumGrantResult {
  const PremiumGrantResult({required this.granted, this.skipped = const []});
  final int granted;
  final List<({String userId, String reason})> skipped;

  factory PremiumGrantResult.fromJson(Map<String, dynamic> j) => PremiumGrantResult(
    granted: (j['granted'] as num?)?.toInt() ?? 0,
    skipped: [
      for (final s in (j['skipped'] as List? ?? const []))
        (userId: (s as Map)['user_id'] as String, reason: s['reason'] as String),
    ],
  );
}
