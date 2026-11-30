// POST { call_id }  ->  { app_id, user_id, room_id, token, expires_in }
// Gives a person who takes part in a live call a ZEGOCLOUD token (token04) for
// their own id and that call's room. The call (who may ring whom) is decided by
// the database (call_start / call_respond); a token is issued only while the
// call is ringing or accepted and only to its caller or callee. Secrets: ZEGO_APP_ID, ZEGO_SERVER_SECRET (server only).
import { rateLimit, requireUser } from "../_shared/auth.ts";
import { handle, HttpError, json } from "../_shared/http.ts";
import { generateToken04 } from "../_shared/zego_token.ts";

const TTL = 3600;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

Deno.serve((req) =>
  handle(req, async () => {
    if (req.method !== "POST") throw new HttpError(405, "method", "POST only.");
    const { user, asUser } = await requireUser(req);
    await rateLimit(user.id, "call_token", 30, 3600);
    const appId = Number(Deno.env.get("ZEGO_APP_ID") ?? "");
    const secret = (Deno.env.get("ZEGO_SERVER_SECRET") ?? "").trim();
    if (!Number.isInteger(appId) || appId <= 0 || !secret) {
      throw new HttpError(503, "not_configured", "Calling isn't switched on yet.");
    }
    const body = await req.json().catch(() => ({}));
    const callId = String(body.call_id ?? "");
    if (!UUID.test(callId)) throw new HttpError(400, "bad_request", "Invalid call.");
    const { data: ok } = await asUser.rpc("call_token_ok");
    if (ok !== true) throw new HttpError(403, "forbidden", "Calling isn't available for this account.");
    // Runs as the caller: only a call they are in is visible.
    const { data: call } = await asUser.rpc("call_get", { p_call: callId });
    const state = Array.isArray(call) ? call[0]?.state : undefined;
    if (state !== "ringing" && state !== "accepted") throw new HttpError(403, "forbidden", "This call isn't active.");
    let token: string;
    try {
      token = await generateToken04({ appId, userId: user.id, secret, ttlSeconds: TTL });
    } catch (_) {
      throw new HttpError(503, "not_configured", "Calling isn't switched on yet.");
    }
    return json(req, { app_id: appId, user_id: user.id, room_id: `call_${callId}`, token, expires_in: TTL });
  })
);
