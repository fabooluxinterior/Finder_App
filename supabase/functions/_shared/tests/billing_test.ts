import { assertEquals } from "jsr:@std/assert@1";
import { billingRow, tierOf, wouldLowerSpotlight } from "../billing.ts";

Deno.test("tierOf: spotlight wins, peek and the legacy fast_track are Peek", () => {
  assertEquals(tierOf(["spotlight"]), "spotlight");
  assertEquals(tierOf(["peek", "spotlight"]), "spotlight");
  assertEquals(tierOf(["peek"]), "peek");
  assertEquals(tierOf(["fast_track"]), "peek");
});

Deno.test("billingRow: keyed by event id, rupees only for INR", () => {
  const r = billingRow(
    { id: "abc", type: "INITIAL_PURCHASE", price_in_purchased_currency: 149, currency: "INR", expiration_at_ms: 1_800_000_000_000 },
    "u1",
    "spotlight",
  );
  assertEquals(r.event_id, "rc:abc");
  assertEquals(r.amount_rupees, 149);
  assertEquals(r.source, "play");
  const usd = billingRow({ id: "x", type: "RENEWAL", price_in_purchased_currency: 3, currency: "USD" }, "u1", "peek");
  assertEquals(usd.amount_rupees, null);
  assertEquals(usd.period_end, null);
});

Deno.test("wouldLowerSpotlight: only a late Peek event on a running Spotlight is ignored", () => {
  const now = Date.parse("2027-02-01T00:00:00Z");
  const running = { premium_tier: "spotlight", premium_expires_at: "2027-02-20T00:00:00Z" };
  assertEquals(wouldLowerSpotlight("peek", "RENEWAL", running, now), true);
  assertEquals(wouldLowerSpotlight("peek", "PRODUCT_CHANGE", running, now), false); // a deliberate change
  assertEquals(wouldLowerSpotlight("spotlight", "RENEWAL", running, now), false);
  assertEquals(wouldLowerSpotlight("peek", "RENEWAL", { premium_tier: "spotlight", premium_expires_at: "2027-01-01T00:00:00Z" }, now), false); // ended
  assertEquals(wouldLowerSpotlight("peek", "RENEWAL", { premium_tier: "peek", premium_expires_at: null }, now), false);
  assertEquals(wouldLowerSpotlight("peek", "RENEWAL", null, now), false);
});
