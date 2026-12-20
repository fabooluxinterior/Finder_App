// RevenueCat -> Supabase: keeps profiles.is_premium / premium_expires_at in sync.
// Deploy: supabase functions deploy revenuecat-webhook --no-verify-jwt
// Secrets: supabase secrets set REVENUECAT_WEBHOOK_AUTH=<value set in RevenueCat dashboard>
// RevenueCat app_user_id must be the Supabase auth user id (the app calls Purchases.logIn(uid)).
import { createClient } from "jsr:@supabase/supabase-js@2";

import { billingRow, ENTITLEMENTS, GRANT, REVOKE, tierOf, wouldLowerSpotlight } from "../_shared/billing.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  if (req.headers.get("Authorization") !== `Bearer ${Deno.env.get("REVENUECAT_WEBHOOK_AUTH")}`) {
    return new Response("Unauthorized", { status: 401 });
  }

  const { event } = await req.json();
  if (!event) return new Response("Bad request", { status: 400 });

  const entitlements: string[] = event.entitlement_ids ?? [];
  if (entitlements.length && !entitlements.some((e) => ENTITLEMENTS.includes(e))) return new Response("ignored");

  const userIds = [event.app_user_id, ...(event.aliases ?? [])].filter((id: string) => UUID.test(id));
  if (!userIds.length) return new Response("no supabase user", { status: 200 });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  let patch: Record<string, unknown> | null = null;
  if (GRANT.has(event.type)) {
    const tier = tierOf(entitlements);
    // Record the payment once. A repeated callback with the same event id changes nothing (duplicate charge or plan).
    if (event.id) {
      const { error: logError } = await admin.from("billing_events").insert(billingRow(event, userIds[0], tier));
      if (logError) {
        if (logError.code === "23505") return new Response("duplicate");
        // 42P01: the payment-log table is not there yet (migration not applied). Plans must still be granted.
        if (logError.code !== "42P01") return new Response(logError.message, { status: 500 });
      }
    }
    // A late Peek event never lowers a Spotlight that is still running.
    const { data: current } = await admin.from("profiles").select("premium_tier, premium_expires_at").eq("id", userIds[0]).maybeSingle();
    if (wouldLowerSpotlight(tier, event.type, current)) return new Response("ignored: Spotlight is still active");
    patch = {
      is_premium: true,
      premium_tier: tier,
      premium_expires_at: event.expiration_at_ms ? new Date(event.expiration_at_ms).toISOString() : null,
    };
  } else if (REVOKE.has(event.type)) {
    patch = { is_premium: false, premium_expires_at: null, premium_tier: null };
  }
  // CANCELLATION / BILLING_ISSUE: access continues until EXPIRATION arrives.
  if (!patch) return new Response("noop");

  const { error } = await admin.from("profiles").update(patch).in("id", userIds);
  if (error) return new Response(error.message, { status: 500 });
  return new Response("ok");
});
