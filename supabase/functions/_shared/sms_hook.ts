// Sign-in codes by SMS through Supabase's "Send SMS" auth hook and MSG91.
// Pure helpers (testable). The hook secret, the MSG91 key and the code never
// appear in a response, an error or a log line; only the last 4 digits of a
// number are ever logged.

export interface SmsHookPayload {
  user?: { id?: string; phone?: string };
  sms?: { otp?: string };
}

const b64 = (s: string): Uint8Array<ArrayBuffer> => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

/** Standard Webhooks signature (what Supabase auth hooks send). The secret is
 *  "v1,whsec_<base64>". Rejects stale timestamps (5 minutes). */
export async function verifyHookSignature(
  body: string,
  headers: Headers,
  secret: string,
  nowMs: number = Date.now(),
): Promise<boolean> {
  const id = headers.get("webhook-id");
  const ts = headers.get("webhook-timestamp");
  const sigs = headers.get("webhook-signature");
  if (!id || !ts || !sigs || !secret) return false;
  const t = Number(ts);
  if (!Number.isFinite(t) || Math.abs(nowMs / 1000 - t) > 300) return false;
  let keyBytes: Uint8Array<ArrayBuffer>;
  try {
    keyBytes = b64(secret.replace(/^v1,/, "").replace(/^whsec_/, ""));
  } catch (_) {
    return false;
  }
  const key = await crypto.subtle.importKey("raw", keyBytes, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${id}.${ts}.${body}`)));
  const expected = btoa(String.fromCharCode(...mac));
  let ok = false;
  for (const part of sigs.split(" ")) {
    const [ver, sig] = part.split(",");
    if (ver !== "v1" || !sig || sig.length !== expected.length) continue;
    let diff = 0;
    for (let i = 0; i < sig.length; i++) diff |= sig.charCodeAt(i) ^ expected.charCodeAt(i);
    if (diff === 0) ok = true;
  }
  return ok;
}

/** "+91 91887-74739" / "919188774739" -> "919188774739" (MSG91 wants the country
 *  code without "+"). Only Indian mobile numbers are accepted: this stops
 *  SMS-pumping abuse and surprise costs. Returns null for anything else. */
export function indianMobile(input: string | undefined): string | null {
  const d = (input ?? "").replace(/\D/g, "");
  return /^91[6-9]\d{9}$/.test(d) ? d : null;
}

export const maskNumber = (d: string) => `******${d.slice(-4)}`;

export type SendResult = "sent" | "not_configured" | "refused" | "failed";

export type Env = (name: string) => string | undefined;

/** Receives a small, safe description of what the provider answered (never the key, never the code). */
export type Trace = (info: Record<string, unknown>) => void;

/** What the provider answered, reduced to fields that are safe to log: runs of 4 or more digits (codes, numbers) are
 *  replaced, text is cut short, and nothing from the request is included. */
export function summarizeReply(status: number, text: string): Record<string, unknown> {
  const clean = (v: unknown) => (typeof v === "string" ? v.replace(/\d{4,}/g, "#").slice(0, 160) : undefined);
  // deno-lint-ignore no-explicit-any
  let j: any = null;
  try {
    j = JSON.parse(text);
  } catch (_) { /* not JSON */ }
  return {
    http: status,
    success: typeof j?.success === "boolean" ? j.success : undefined,
    code: typeof j?.statusCode === "number" ? j.statusCode : clean(j?.code),
    message: clean(j?.message ?? j?.error),
    status: clean(j?.data?.status),
    id: typeof j?.data?.messageId === "string" ? j.data.messageId.slice(0, 40) : undefined,
    raw: j ? undefined : clean(text.slice(0, 120)),
  };
}

/** Sends the code Supabase generated through MSG91's OTP API (template with the
 *  DLT-approved text). MSG91 can answer HTTP 200 with {"type":"error"}, so the
 *  body is checked as well. */
export async function sendMsg91Otp(
  mobile: string,
  otp: string,
  env: Env,
  f: typeof fetch = fetch,
): Promise<SendResult> {
  const key = (env("MSG91_AUTHKEY") ?? "").trim();
  const template = (env("MSG91_TEMPLATE_ID") ?? "").trim();
  if (!key || !template) return "not_configured";
  if (!/^\d{4,9}$/.test(otp)) return "refused";
  const url = new URL("https://control.msg91.com/api/v5/otp");
  url.searchParams.set("template_id", template);
  url.searchParams.set("mobile", mobile);
  url.searchParams.set("otp", otp);
  url.searchParams.set("otp_length", String(otp.length));
  url.searchParams.set("otp_expiry", "10");
  try {
    const res = await f(url, {
      method: "POST",
      headers: { authkey: key, "Content-Type": "application/json", Accept: "application/json" },
      body: "{}",
      signal: AbortSignal.timeout(10_000),
    });
    const text = await res.text();
    if (!res.ok) return "failed";
    try {
      const j = JSON.parse(text);
      if (String(j?.type ?? "").toLowerCase() === "error") return "failed";
    } catch (_) { /* non-JSON success body */ }
    return "sent";
  } catch (_) {
    return "failed";
  }
}

/** Sends the code Supabase generated through StartMessaging (send-only REST API:
 *  our side generates and checks the code, the service only delivers it).
 *  POST {base}/otp/send  X-API-Key  {phoneNumber:"+91...", variables:{otp}}.
 *  `STARTMESSAGING_BASE_URL` may override the base (default api.startmessaging.com).
 *  The key and the code never appear in a URL, a result or a log. One retry on a
 *  network error or a 5xx answer; a 4xx is final. */
export async function sendStartMessagingOtp(
  mobile: string,
  otp: string,
  env: Env,
  f: typeof fetch = fetch,
  trace?: Trace,
): Promise<SendResult> {
  const key = (env("STARTMESSAGING_API_KEY") ?? "").trim();
  if (!key) return "not_configured";
  if (!/^\d{4,9}$/.test(otp)) return "refused";
  const base = ((env("STARTMESSAGING_BASE_URL") ?? "").trim() || "https://api.startmessaging.com").replace(/\/+$/, "");
  if (!base.startsWith("https://")) return "not_configured";
  const template = (env("STARTMESSAGING_TEMPLATE_ID") ?? "").trim();
  // Templates may carry the app's name ("Your {{appName}} OTP is {{otp}}"): it is always sent, "Vouby" unless overridden.
  const appName = ((env("STARTMESSAGING_APP_NAME") ?? "").trim() || "Vouby").slice(0, 30);
  const body: Record<string, unknown> = { phoneNumber: `+${mobile}`, variables: { otp, appName } };
  if (template) body.templateId = template;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const res = await f(`${base}/otp/send`, {
        method: "POST",
        headers: { "X-API-Key": key, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(10_000),
      });
      const text = await res.text();
      trace?.({ provider: "startmessaging", attempt, ...summarizeReply(res.status, text) });
      if (res.status >= 500) continue;
      if (!res.ok) return "failed";
      try {
        if (JSON.parse(text)?.success === false) return "failed";
      } catch (_) { /* non-JSON success body */ }
      return "sent";
    } catch (_) {
      trace?.({ provider: "startmessaging", attempt, error: "network_or_timeout" });
      /* network error or timeout: retry once */
    }
  }
  return "failed";
}

/** Which provider texts the code: SMS_PROVIDER=startmessaging | msg91.
 *  Unset: StartMessaging when its key exists, otherwise MSG91 (old behaviour). */
export function smsProvider(env: Env): "startmessaging" | "msg91" {
  const p = (env("SMS_PROVIDER") ?? "").trim().toLowerCase();
  if (p === "startmessaging" || p === "msg91") return p;
  return (env("STARTMESSAGING_API_KEY") ?? "").trim() ? "startmessaging" : "msg91";
}

export function sendSmsOtp(mobile: string, otp: string, env: Env, f: typeof fetch = fetch, trace?: Trace): Promise<SendResult> {
  return smsProvider(env) === "startmessaging" ? sendStartMessagingOtp(mobile, otp, env, f, trace) : sendMsg91Otp(mobile, otp, env, f);
}
