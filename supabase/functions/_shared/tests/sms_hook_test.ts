import { assert, assertEquals } from "jsr:@std/assert@1";
import { indianMobile, maskNumber, sendMsg91Otp, sendStartMessagingOtp, smsProvider, summarizeReply, verifyHookSignature } from "../sms_hook.ts";

const raw = crypto.getRandomValues(new Uint8Array(new ArrayBuffer(24)));
const secret = "v1,whsec_" + btoa(String.fromCharCode(...raw));

async function sign(body: string, id: string, ts: number) {
  const key = await crypto.subtle.importKey("raw", raw, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${id}.${ts}.${body}`)));
  return "v1," + btoa(String.fromCharCode(...mac));
}

Deno.test("sms hook: only Supabase's signed call is accepted", async () => {
  const body = '{"user":{"phone":"919188774739"},"sms":{"otp":"123456"}}';
  const ts = Math.floor(Date.now() / 1000);
  const h = (sig: string, t = ts) =>
    new Headers({ "webhook-id": "msg_1", "webhook-timestamp": String(t), "webhook-signature": sig });
  assert(await verifyHookSignature(body, h(await sign(body, "msg_1", ts)), secret));
  assert(await verifyHookSignature(body, h("v1,bogus " + (await sign(body, "msg_1", ts))), secret), "one valid of several");
  assert(
    !(await verifyHookSignature(body.replace("123456", "654321"), h(await sign(body, "msg_1", ts)), secret)),
    "body changed",
  );
  assert(!(await verifyHookSignature(body, h(await sign(body, "msg_1", ts - 3600), ts - 3600), secret)), "stale");
  assert(!(await verifyHookSignature(body, new Headers(), secret)), "no headers");
  assert(!(await verifyHookSignature(body, h(await sign(body, "msg_1", ts)), "")), "no secret configured");
});

Deno.test("sms hook: Indian mobile numbers only", () => {
  assertEquals(indianMobile("919188774739"), "919188774739");
  assertEquals(indianMobile("+91 91887-74739"), "919188774739");
  for (const bad of [undefined, "", "9188774739", "14155552671", "+4479112345678", "915188774739", "9191887747390"]) {
    assertEquals(indianMobile(bad), null, String(bad));
  }
  assertEquals(maskNumber("919188774739"), "******4739");
});

Deno.test("sms hook: the MSG91 request, and failures never leak the key or the code", async () => {
  const env = (k: string) => ({ MSG91_AUTHKEY: "secret-auth-key", MSG91_TEMPLATE_ID: "tmpl_123" } as Record<string, string>)[k];
  assertEquals(await sendMsg91Otp("919188774739", "123456", () => undefined), "not_configured");

  let url = "";
  let key = "";
  let method = "";
  const ok = async (u: string | URL | Request, init?: RequestInit) => {
    url = String(u);
    method = String(init?.method);
    key = new Headers(init?.headers).get("authkey") ?? "";
    return new Response(JSON.stringify({ type: "success", message: "ok" }), { status: 200 });
  };
  assertEquals(await sendMsg91Otp("919188774739", "123456", env, ok), "sent");
  const u = new URL(url);
  assertEquals(u.origin + u.pathname, "https://control.msg91.com/api/v5/otp");
  assertEquals(method, "POST");
  assertEquals(u.searchParams.get("template_id"), "tmpl_123");
  assertEquals(u.searchParams.get("mobile"), "919188774739");
  assertEquals(u.searchParams.get("otp"), "123456");
  assertEquals(key, "secret-auth-key");
  assert(!url.includes("secret-auth-key"), "the key goes in a header, never in the URL");

  // MSG91 reports some failures as HTTP 200 + {"type":"error"}.
  assertEquals(
    await sendMsg91Otp(
      "919188774739",
      "123456",
      env,
      async () => new Response('{"type":"error","message":"Template not found"}', { status: 200 }),
    ),
    "failed",
  );
  assertEquals(await sendMsg91Otp("919188774739", "123456", env, async () => new Response("no", { status: 401 })), "failed");
  assertEquals(
    await sendMsg91Otp("919188774739", "123456", env, async () => {
      throw new Error("offline");
    }),
    "failed",
  );
  assertEquals(await sendMsg91Otp("919188774739", "12", env, ok), "refused", "not a valid code");
});

Deno.test("sms hook: the StartMessaging request, retries, and no leaks", async () => {
  const env = (k: string) => ({ STARTMESSAGING_API_KEY: "sm_live_secret" } as Record<string, string>)[k];
  assertEquals(await sendStartMessagingOtp("919188774739", "123456", () => undefined), "not_configured");

  let url = "";
  let sent: Record<string, unknown> = {};
  let hdr = new Headers();
  const ok = async (u: string | URL | Request, init?: RequestInit) => {
    url = String(u);
    hdr = new Headers(init?.headers);
    sent = JSON.parse(String(init?.body));
    return new Response(JSON.stringify({ success: true, statusCode: 201, data: { status: "queued" } }), { status: 201 });
  };
  assertEquals(await sendStartMessagingOtp("919188774739", "123456", env, ok), "sent");
  assertEquals(url, "https://api.startmessaging.com/otp/send");
  assertEquals(hdr.get("X-API-Key"), "sm_live_secret");
  assertEquals(sent, { phoneNumber: "+919188774739", variables: { otp: "123456", appName: "Vouby" } });
  assert(!url.includes("sm_live_secret"));

  const withTemplate = (k: string) => (k === "STARTMESSAGING_TEMPLATE_ID" ? "t1" : env(k));
  await sendStartMessagingOtp("919188774739", "123456", withTemplate, ok);
  assertEquals(sent.templateId, "t1");
  const named = (k: string) => (k === "STARTMESSAGING_APP_NAME" ? "  Vouby Dating  " : env(k));
  await sendStartMessagingOtp("919188774739", "123456", named, ok);
  assertEquals((sent.variables as Record<string, string>).appName, "Vouby Dating");

  // 4xx is final (no retry); 5xx and network errors retry once.
  let calls = 0;
  assertEquals(
    await sendStartMessagingOtp("919188774739", "123456", env, async () => {
      calls++;
      return new Response("no", { status: 401 });
    }),
    "failed",
  );
  assertEquals(calls, 1);
  calls = 0;
  assertEquals(
    await sendStartMessagingOtp("919188774739", "123456", env, async () => {
      calls++;
      return calls === 1 ? new Response("x", { status: 503 }) : new Response('{"success":true}', { status: 201 });
    }),
    "sent",
  );
  assertEquals(calls, 2);
  calls = 0;
  assertEquals(
    await sendStartMessagingOtp("919188774739", "123456", env, async () => {
      calls++;
      throw new Error("offline");
    }),
    "failed",
  );
  assertEquals(calls, 2);
  assertEquals(
    await sendStartMessagingOtp("919188774739", "123456", env, async () => new Response('{"success":false}', { status: 200 })),
    "failed",
  );
  assertEquals(await sendStartMessagingOtp("919188774739", "12", env, ok), "refused");
});

Deno.test("sms hook: provider selection", () => {
  const e = (m: Record<string, string>) => (k: string) => m[k];
  assertEquals(smsProvider(e({})), "msg91");
  assertEquals(smsProvider(e({ STARTMESSAGING_API_KEY: "k" })), "startmessaging");
  assertEquals(smsProvider(e({ STARTMESSAGING_API_KEY: "k", SMS_PROVIDER: "msg91" })), "msg91");
  assertEquals(smsProvider(e({ SMS_PROVIDER: "StartMessaging" })), "startmessaging");
});

Deno.test("sms hook: what the provider answered is logged safely", async () => {
  const env = (k: string) => ({ STARTMESSAGING_API_KEY: "sm_live_secret" } as Record<string, string>)[k];
  const seen: Record<string, unknown>[] = [];
  const f = async () =>
    new Response(JSON.stringify({ success: true, statusCode: 201, message: "OTP 123456 queued for +919188774739", data: { status: "queued", messageId: "m_abc123" } }), { status: 201 });
  assertEquals(await sendStartMessagingOtp("919188774739", "123456", env, f, (i) => seen.push(i)), "sent");
  assertEquals(seen.length, 1);
  const line = JSON.stringify(seen[0]);
  assert(line.includes("queued") && line.includes("m_abc123") && line.includes('"http":201'));
  assert(!line.includes("123456") && !line.includes("919188774739") && !line.includes("sm_live_secret"), "no code, number or key in the log");
  // Not JSON: a short cleaned excerpt only.
  assertEquals(summarizeReply(502, "Bad gateway 99999").raw, "Bad gateway #");
  // A failure is described too.
  const bad: Record<string, unknown>[] = [];
  await sendStartMessagingOtp("919188774739", "123456", env, async () => new Response('{"success":false,"message":"Template not approved"}', { status: 400 }), (i) => bad.push(i));
  assertEquals(bad[0].message, "Template not approved");
});
