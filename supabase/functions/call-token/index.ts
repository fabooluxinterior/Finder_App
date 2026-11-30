// POST {}  ->  { app_id, user_id, token, expires_in }
// Gives the signed-in person a ZEGOCLOUD call token (token04) for their own id.
// The token only proves who they are; who may call whom is decided by the
// database (call_authorize) before the app rings anyone. Suspended or banned
// accounts get none. Secrets: ZEGO_APP_ID, ZEGO_SERVER_SECRET (server only).
import { rateLimit, requireUser } from "../_shared/auth.ts";
import { handle, HttpError, json } from "../_shared/http.ts";
import { generateToken04 } from "../_shared/zego_token.ts";

const TTL = 3600;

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
    const { data: ok } = await asUser.rpc("call_token_ok");
    if (ok !== true) throw new HttpError(403, "forbidden", "Calling isn't available for this account.");
    let token: string;
    try {
      token = await generateToken04({ appId, userId: user.id, secret, ttlSeconds: TTL });
    } catch (_) {
      throw new HttpError(503, "not_configured", "Calling isn't switched on yet.");
    }
    return json(req, { app_id: appId, user_id: user.id, token, expires_in: TTL });
  })
);
