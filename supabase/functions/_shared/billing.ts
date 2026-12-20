// Pure helpers for the RevenueCat webhook (kept apart from the request handler so they can be tested).

export type Tier = "peek" | "spotlight";

// "fast_track" is the original ₹79 entitlement and counts as Peek. "peek" and "spotlight" are the two plans.
export const ENTITLEMENTS = ["fast_track", "peek", "spotlight"];
export const GRANT = new Set([
  "INITIAL_PURCHASE", "RENEWAL", "UNCANCELLATION", "PRODUCT_CHANGE", "NON_RENEWING_PURCHASE", "SUBSCRIPTION_EXTENDED",
]);
export const REVOKE = new Set(["EXPIRATION", "REFUND"]);

// Spotlight includes everything in Peek; anything else (including the original fast_track) is Peek.
export function tierOf(entitlements: string[]): Tier {
  return entitlements.includes("spotlight") ? "spotlight" : "peek";
}

// One payment-log row for a granting event. The event id is the idempotency key: a repeated callback hits the unique
// constraint and is ignored. Amounts are stored only when RevenueCat reports Indian rupees.
export function billingRow(event: Record<string, unknown>, userId: string, tier: Tier) {
  const price = typeof event.price_in_purchased_currency === "number" ? event.price_in_purchased_currency : null;
  const currency = typeof event.currency === "string" ? event.currency : null;
  const exp = typeof event.expiration_at_ms === "number" ? new Date(event.expiration_at_ms).toISOString() : null;
  return {
    event_id: `rc:${String(event.id ?? "")}`,
    user_id: userId,
    tier,
    event_type: String(event.type ?? ""),
    amount_rupees: currency === "INR" ? price : null,
    currency,
    source: "play",
    period_end: exp,
  };
}

// A late or out-of-order Peek event must not lower a Spotlight that is still running (a deliberate PRODUCT_CHANGE may).
export function wouldLowerSpotlight(
  tier: Tier,
  eventType: string,
  current: { premium_tier?: string | null; premium_expires_at?: string | null } | null,
  now = Date.now(),
): boolean {
  if (tier !== "peek" || eventType === "PRODUCT_CHANGE" || !current) return false;
  if (current.premium_tier !== "spotlight") return false;
  const end = current.premium_expires_at ? Date.parse(current.premium_expires_at) : Infinity;
  return end > now;
}
