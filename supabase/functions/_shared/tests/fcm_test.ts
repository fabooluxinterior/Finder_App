import { assert, assertEquals } from "jsr:@std/assert@1";
import { buildDeliveryMessage, buildMessage, parseServiceAccount, signServiceJwt } from "../fcm.ts";

async function testKeyPem(): Promise<{ pem: string; pub: CryptoKey }> {
  const kp = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", kp.privateKey));
  let s = "";
  for (const b of der) s += String.fromCharCode(b);
  return { pem: `-----BEGIN PRIVATE KEY-----\n${btoa(s)}\n-----END PRIVATE KEY-----\n`, pub: kp.publicKey };
}

Deno.test("service account: missing or incomplete means not configured", () => {
  assertEquals(parseServiceAccount(undefined), null);
  assertEquals(parseServiceAccount("not json"), null);
  assertEquals(parseServiceAccount('{"project_id":"p"}'), null);
  assert(parseServiceAccount('{"project_id":"p","client_email":"e@x","private_key":"k"}'));
});

Deno.test("JWT is RS256, scoped to messaging, one hour, and verifies", async () => {
  const { pem, pub } = await testKeyPem();
  const jwt = await signServiceJwt({ project_id: "p", client_email: "svc@p.iam.gserviceaccount.com", private_key: pem }, 1000);
  const [h, c, sig] = jwt.split(".");
  const dec = (x: string) => JSON.parse(atob(x.replaceAll("-", "+").replaceAll("_", "/")));
  assertEquals(dec(h), { alg: "RS256", typ: "JWT" });
  const claims = dec(c);
  assertEquals(claims.scope, "https://www.googleapis.com/auth/firebase.messaging");
  assertEquals(claims.iss, "svc@p.iam.gserviceaccount.com");
  assertEquals(claims.exp - claims.iat, 3600);
  const raw = Uint8Array.from(atob(sig.replaceAll("-", "+").replaceAll("_", "/") + "=".repeat((4 - (sig.length % 4)) % 4)), (x) => x.charCodeAt(0));
  assert(await crypto.subtle.verify("RSASSA-PKCS1-v1_5", pub, raw, new TextEncoder().encode(`${h}.${c}`)));
});

Deno.test("message carries title and body as a notification (popup)", () => {
  const m = buildMessage("tok", "Hello", "World");
  assertEquals(m.message.notification, { title: "Hello", body: "World" });
  assertEquals(m.message.token, "tok");
});

import { firstName, isUuid, messageNotice, secretMatches } from "../push_message.ts";

Deno.test("chat push: only the sender's first name, never content", () => {
  assertEquals(messageNotice("Anil Krishna"), { title: "Anil", body: "Sent you a message" });
  assertEquals(firstName(""), "Someone");
  assertEquals(firstName(null), "Someone");
  const n = buildMessage("t", "A", "B", { kind: "message", tag: "chat-1" }).message.android.notification;
  assertEquals(n.channel_id, "messages");
  assertEquals(n.tag, "chat-1");
  assertEquals(n.notification_priority, "PRIORITY_HIGH");
  assertEquals(buildMessage("t", "A", "B").message.android.notification.channel_id, "announcements");
});

Deno.test("chat push: shared secret is checked strictly", () => {
  assert(secretMatches("abc123", "abc123"));
  assert(!secretMatches("abc124", "abc123"));
  assert(!secretMatches("abc", "abc123"));
  assert(!secretMatches(null, "abc123"));
  assert(!secretMatches("anything", undefined), "no configured secret means nobody is allowed");
  assert(!secretMatches("", ""));
  assert(isUuid("11111111-2222-3333-4444-555555555555"));
  assert(!isUuid("x"));
});

Deno.test("service account: tolerates quote marks added when pasting", () => {
  const plain = '{"project_id":"p","client_email":"e@x","private_key":"k"}';
  assert(parseServiceAccount(plain));
  assert(parseServiceAccount(`"${plain}"`), "plain JSON inside quote marks");
  assert(parseServiceAccount(JSON.stringify(plain)), "JSON-encoded string");
  assert(parseServiceAccount(`  \n${plain}\n `), "surrounding whitespace");
  assert(parseServiceAccount('"project_id":"p","client_email":"e@x","private_key":"k"'), "braces left out when copying");
  assertEquals(parseServiceAccount('"just words"'), null);
});

import { CALL_SOUND, channelFor, isCallRing } from "../fcm.ts";
Deno.test("each notification kind goes to a high-importance channel", () => {
  assertEquals(channelFor("message"), "messages");
  assertEquals(channelFor("announcement"), "announcements");
  for (const k of ["request", "match", "suggestions", "trial_24h", "ticket_update", "moderation"]) assertEquals(channelFor(k), "updates", k);
});

Deno.test("delivery message is silent data only, high priority, and carries just the message id", () => {
  const m = buildDeliveryMessage("tok", "11111111-1111-4111-8111-111111111111").message as Record<string, unknown>;
  assertEquals(m.token, "tok");
  assertEquals(m.notification, undefined);
  assertEquals(m.data, { kind: "delivery", message_id: "11111111-1111-4111-8111-111111111111" });
  assertEquals((m.android as { priority: string }).priority, "HIGH");
});

Deno.test("an incoming-call push rings on the calls channel with Vouby's own sound; other pushes are unchanged", () => {
  assert(isCallRing("call", "Meera is calling you 📞"));
  assert(!isCallRing("call", "Calling is open 📞"));
  assert(!isCallRing("message", "Meera is calling you"));
  assertEquals(channelFor("call", true), "calls");
  assertEquals(channelFor("call"), "updates");
  const ring = buildMessage("t", "Meera is calling you 📞", "Open Vouby to answer.", { kind: "call", tag: "call-1", ring: true }).message.android.notification as Record<string, unknown>;
  assertEquals(ring.channel_id, "calls");
  assertEquals(ring.sound, CALL_SOUND);
  assertEquals(ring.default_sound, undefined);
  const plain = buildMessage("t", "A", "B", { kind: "message" }).message.android.notification as Record<string, unknown>;
  assertEquals(plain.default_sound, true);
  assertEquals(plain.sound, undefined);
});
