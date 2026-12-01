import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import encodeWebp from "npm:@jsquash/webp@1.5.0/encode.js";
import { fitBox, RejectedImage, sanitizeImage, sniff, stripWebp, webpInfo } from "../image.ts";
import { openMedia, openSecret, resetKeyringForTests, rewrapDek, sealMedia, sealSecret } from "../media_crypto.ts";
import {
  authorizeUrl,
  exchangeCode,
  importAll,
  mapArtists,
  mapTrack,
  pickImage,
  ReauthRequired,
  recentlyPlayed,
  refreshAccess,
  ScopeMissing,
  SpotifyRateLimited,
  topArtists,
} from "../spotify.ts";
import { rejectionReason, azureEndpoint, betaAutoApproveActive, decide, decideAzure, decideOpenAI, moderate, profilePhotoVerdict } from "../moderation.ts";

const dir = new URL(".", import.meta.url);
const key = () => btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))));

Deno.test("image: re-encodes JPEG to WebP inside 1080 px and strips EXIF/GPS", async () => {
  const src = await Deno.readFile(new URL("gps.jpg", dir));
  assert(new TextDecoder("latin1").decode(src).includes("SecretPhone"));
  const out = await sanitizeImage(src);
  assert(Math.max(out.width, out.height) <= 1080);
  const text = new TextDecoder("latin1").decode(out.webp);
  assert(text.startsWith("RIFF") && text.slice(8, 12) === "WEBP");
  assert(!text.includes("SecretPhone") && !text.includes("Exif") && !text.includes("GPS"));
  assert(out.webp.length <= 100 * 1024);
});

Deno.test("image: rejects files whose bytes aren't a real image, whatever the name", async () => {
  const fake = await Deno.readFile(new URL("fake.jpg", dir));
  assertEquals(sniff(fake), null);
  await assertRejects(() => sanitizeImage(fake), RejectedImage);
  // Valid JPEG header but truncated body
  const src = await Deno.readFile(new URL("gps.jpg", dir));
  await assertRejects(() => sanitizeImage(src.slice(0, 400)), RejectedImage);
});

Deno.test("media crypto: roundtrip, tamper, swapped id, rotation", async () => {
  const v1 = key(), v2 = key();
  Deno.env.set("MEDIA_KEKS", JSON.stringify({ v1 }));
  Deno.env.set("MEDIA_KEK_ACTIVE", "v1");
  resetKeyringForTests();
  const id = crypto.randomUUID();
  const plain = new TextEncoder().encode("pixels");
  const s = await sealMedia(id, plain);
  assert(!new TextDecoder().decode(s.ciphertext).includes("pixels"));
  const row = { wrapped_dek: s.wrappedDek, kek_id: s.kekId, nonce: s.nonce, sha256: s.sha256 };
  assertEquals(await openMedia(id, row, s.ciphertext), plain);

  const bad = s.ciphertext.slice();
  bad[0] ^= 1;
  await assertRejects(() => openMedia(id, row, bad));
  await assertRejects(() => openMedia(crypto.randomUUID(), row, s.ciphertext)); // AAD binds the id

  Deno.env.set("MEDIA_KEKS", JSON.stringify({ v1, v2 }));
  Deno.env.set("MEDIA_KEK_ACTIVE", "v2");
  resetKeyringForTests();
  const next = (await rewrapDek(id, s.wrappedDek, "v1"))!;
  assertEquals(next.kekId, "v2");
  assertEquals(await openMedia(id, { ...row, wrapped_dek: next.wrappedDek, kek_id: "v2" }, s.ciphertext), plain);

  Deno.env.set("MEDIA_KEKS", JSON.stringify({ v2 })); // v1 retired
  resetKeyringForTests();
  await assertRejects(() => openMedia(id, row, s.ciphertext));
});

Deno.test("moderation thresholds", () => {
  assertEquals(decide({ adult: "VERY_UNLIKELY", racy: "UNLIKELY", violence: "VERY_UNLIKELY" }), "approved");
  assertEquals(decide({ adult: "POSSIBLE" }), "pending");
  assertEquals(decide({ racy: "LIKELY" }), "pending");
  assertEquals(decide({ adult: "LIKELY" }), "rejected");
  assertEquals(decide({ racy: "VERY_LIKELY" }), "rejected");
  assertEquals(decide({}), "approved");
});

Deno.test("moderation (OpenAI scores): safe passes, doubtful goes to a person, explicit is rejected", () => {
  assertEquals(decideOpenAI({ sexual: 0.02, violence: 0.01 }), "approved");
  assertEquals(decideOpenAI({ sexual: 0.12 }), "approved", "swimwear-level scores pass");
  assertEquals(decideOpenAI({ sexual: 0.45 }), "pending");
  assertEquals(decideOpenAI({ sexual: 0.01 }, { sexual: true }), "pending", "anything OpenAI flags is reviewed");
  assertEquals(decideOpenAI({ "violence/graphic": 0.4 }), "pending");
  assertEquals(decideOpenAI({ "sexual/minors": 0.08 }), "pending");
  assertEquals(decideOpenAI({ sexual: 0.93 }), "rejected");
  assertEquals(decideOpenAI({ "sexual/minors": 0.5 }), "rejected");
  assertEquals(decideOpenAI({}), "approved");
});

Deno.test("moderation: the closed-beta auto-approve expires by itself", () => {
  const env = (v?: string) => (k: string) => (k === "MODERATION_AUTO_APPROVE_UNTIL" ? v : undefined);
  const d = (s: string) => new Date(s);
  assertEquals(betaAutoApproveActive(env(undefined), d("2026-11-12T10:00:00Z")), false, "off unless set");
  assertEquals(betaAutoApproveActive(env("2026-11-26"), d("2026-11-12T10:00:00Z")), true);
  assertEquals(betaAutoApproveActive(env("2026-11-26"), d("2026-11-26T23:00:00Z")), true, "through the end of that day");
  assertEquals(betaAutoApproveActive(env("2026-11-26"), d("2026-11-27T00:00:01Z")), false, "expired");
  for (const bad of ["", "soon", "2026-13-45x", "26-11-2026"]) {
    assertEquals(betaAutoApproveActive(env(bad), d("2026-11-12T10:00:00Z")), false, bad);
  }
});

Deno.test("moderation (provider choice, failures, secrecy)", async () => {
  const img = new Uint8Array([1, 2, 3]);
  const none = await moderate(img, () => undefined);
  assertEquals(none, { status: "pending", labels: { provider: "none" } });

  let url = "";
  let auth = "";
  let sent = "";
  const ok =
    (scores: Record<string, number>, categories: Record<string, boolean> = {}) =>
    async (u: string | URL | Request, init?: RequestInit) => {
      url = String(u);
      auth = new Headers(init?.headers).get("Authorization") ?? "";
      sent = String(init?.body);
      return new Response(JSON.stringify({ results: [{ category_scores: scores, categories }] }), { status: 200 });
    };
  const env = (k: string) => ({ OPENAI_API_KEY: "sk-secret-key" } as Record<string, string>)[k];

  const safe = await moderate(img, env, ok({ sexual: 0.01, violence: 0.0 }));
  assertEquals(safe.status, "approved");
  assertEquals(url, "https://api.openai.com/v1/moderations");
  assertEquals(auth, "Bearer sk-secret-key");
  assert(sent.includes("data:image/webp;base64,"));
  assert(!JSON.stringify(safe).includes("sk-secret-key"), "key never in the verdict");
  assertEquals(safe.labels.provider, "openai");

  assertEquals((await moderate(img, env, ok({ sexual: 0.5 }))).status, "pending");
  assertEquals((await moderate(img, env, ok({ sexual: 0.95 }))).status, "rejected");

  // Provider errors, bad answers and network failures never approve and never throw.
  assertEquals((await moderate(img, env, async () => new Response("", { status: 429 }))).status, "pending");
  assertEquals((await moderate(img, env, async () => new Response("{}", { status: 200 }))).status, "pending");
  assertEquals(
    (await moderate(img, env, async () => {
      throw new Error("offline");
    })).status,
    "pending",
  );

  // OpenAI wins when both keys exist; MODERATION_PROVIDER can force Google.
  const both = (k: string) => ({ OPENAI_API_KEY: "a", GOOGLE_VISION_API_KEY: "b" } as Record<string, string>)[k];
  await moderate(img, both, ok({}));
  assert(url.includes("openai.com"));
  const forced = (k: string) =>
    ({ OPENAI_API_KEY: "a", GOOGLE_VISION_API_KEY: "b", MODERATION_PROVIDER: "google" } as Record<string, string>)[k];
  const g = await moderate(img, forced, async (u) => {
    url = String(u);
    return new Response(
      JSON.stringify({
        responses: [{ safeSearchAnnotation: { adult: "VERY_UNLIKELY", racy: "UNLIKELY", violence: "VERY_UNLIKELY" } }],
      }),
      { status: 200 },
    );
  });
  assert(url.includes("vision.googleapis.com"));
  assertEquals(g.status, "approved");
});

// ---------------------------------------------------------------- client WebP intake

function chunk(fourcc: string, data: Uint8Array) {
  const pad = data.length & 1;
  const out = new Uint8Array(8 + data.length + pad);
  out.set(new TextEncoder().encode(fourcc), 0);
  new DataView(out.buffer).setUint32(4, data.length, true);
  out.set(data, 8);
  return out;
}
function riff(chunks: Uint8Array[]) {
  const body = chunks.reduce((n, c) => n + c.length, 0);
  const out = new Uint8Array(12 + body);
  out.set(new TextEncoder().encode("RIFF"), 0);
  new DataView(out.buffer).setUint32(4, 4 + body, true);
  out.set(new TextEncoder().encode("WEBP"), 8);
  let o = 12;
  for (const c of chunks) {
    out.set(c, o);
    o += c.length;
  }
  return out;
}

Deno.test("image: keeps a client WebP's pixels but strips EXIF/XMP chunks", async () => {
  // Build a real 400x300 WebP, then wrap it in an extended file carrying metadata.
  await sanitizeImage(await Deno.readFile(new URL("gps.jpg", dir))); // initialises codecs
  const px = new ImageData(new Uint8ClampedArray(400 * 300 * 4).fill(180), 400, 300);
  const simple = new Uint8Array(await encodeWebp(px, { quality: 70 }));
  const vp8 = simple.subarray(12);
  const x = new Uint8Array(10);
  x[0] = 0x08 | 0x04; // EXIF + XMP flags
  x.set([(399) & 0xff, (399 >> 8) & 0xff, 0, (299) & 0xff, (299 >> 8) & 0xff, 0], 4);
  const tagged = riff([
    chunk("VP8X", x),
    vp8,
    chunk("EXIF", new TextEncoder().encode("SecretPhone 98765")),
    chunk("XMP ", new TextEncoder().encode("<gps>9.93,76.26</gps>")),
  ]);
  assertEquals(webpInfo(tagged), { w: 400, h: 300, animated: false });

  const out = await sanitizeImage(tagged);
  assertEquals([out.width, out.height], [400, 300]);
  const text = new TextDecoder("latin1").decode(out.webp);
  assert(!text.includes("SecretPhone") && !text.includes("gps") && !text.includes("EXIF"));
  assertEquals(out.webp[20] & (0x08 | 0x04), 0, "metadata flags cleared");
  assertEquals(stripWebp(stripWebp(tagged)), stripWebp(tagged));
});

Deno.test("image: rejects animated WebP and lies about dimensions", async () => {
  const x = new Uint8Array(10);
  x[0] = 0x02; // animation flag
  x.set([0x3f, 0x01, 0, 0x3f, 0x01, 0], 4);
  await assertRejects(() => sanitizeImage(riff([chunk("VP8X", x), chunk("ANIM", new Uint8Array(6))])), RejectedImage);
  await assertRejects(() => sanitizeImage(riff([chunk("VP8 ", new Uint8Array(30))])), RejectedImage);
});

Deno.test("image: oversize uploads are fitted into 1080 px with aspect kept", async () => {
  assertEquals(fitBox(4032, 3024), { w: 1080, h: 810 });
  assertEquals(fitBox(1080, 1920), { w: 608, h: 1080 });
  assertEquals(fitBox(800, 600), { w: 800, h: 600 });
  const src = await Deno.readFile(new URL("gps.jpg", dir));
  const out = await sanitizeImage(src);
  assert(Math.max(out.width, out.height) <= 1080 && out.webp.length <= 100 * 1024);
});

// ---------------------------------------------------------------- music connector
Deno.test("music: refresh tokens are sealed per user", async () => {
  Deno.env.set("MEDIA_KEKS", JSON.stringify({ v1: key() }));
  Deno.env.set("MEDIA_KEK_ACTIVE", "v1");
  resetKeyringForTests();
  const s = await sealSecret("music:user-a", "AQB-refresh-token");
  assert(!s.sealed.includes("refresh"));
  assertEquals(await openSecret("music:user-a", s.sealed, s.kekId), "AQB-refresh-token");
  await assertRejects(() => openSecret("music:user-b", s.sealed, s.kekId)); // bound to the user
});

Deno.test("music: artist mapping keeps id, name, medium image, genres", () => {
  const items = [
    {
      id: "4YRxDV8wJFPHPTeXepOstw",
      name: "Sushin Shyam",
      genres: ["malayalam indie", "filmi"],
      images: [{ url: "https://i.scdn.co/image/big", width: 640 }, { url: "https://i.scdn.co/image/mid", width: 320 }, {
        url: "https://i.scdn.co/image/small",
        width: 160,
      }],
    },
    { id: "bad id", name: "x" },
    { id: "1mYsTxnqsietFxj1OgoGbG", name: "A. R. Rahman", images: [{ url: "http://evil.example/x.png", width: 320 }] },
  ];
  assertEquals(mapArtists(items), [
    {
      id: "4YRxDV8wJFPHPTeXepOstw",
      name: "Sushin Shyam",
      image: "https://i.scdn.co/image/mid",
      genres: ["malayalam indie", "filmi"],
    },
    { id: "1mYsTxnqsietFxj1OgoGbG", name: "A. R. Rahman", image: null, genres: [] },
  ]);
  assertEquals(mapArtists(undefined), []);
  assertEquals(pickImage([]), null);
});

function fakeFetch(handler: (url: string, init?: RequestInit) => Response): typeof fetch {
  return ((input: string | URL | Request, init?: RequestInit) => Promise.resolve(handler(String(input), init))) as typeof fetch;
}

Deno.test("music: OAuth requests stay server-side and handle edge cases", async () => {
  Deno.env.set("SPOTIFY_CLIENT_ID", "cid");
  Deno.env.set("SPOTIFY_CLIENT_SECRET", "csecret");
  Deno.env.set("SPOTIFY_REDIRECT_URI", "https://ref.supabase.co/functions/v1/music-callback");
  const url = new URL(authorizeUrl("s".repeat(43)));
  assertEquals(url.searchParams.get("scope"), "user-top-read user-read-recently-played");
  assert(!url.toString().includes("csecret"), "secret never in the browser URL");

  let sentBody = "";
  const ok = fakeFetch((u, init) => {
    if (u.endsWith("/api/token")) {
      sentBody = String(init?.body);
      assertEquals((init?.headers as Record<string, string>).Authorization, `Basic ${btoa("cid:csecret")}`);
      return Response.json({ access_token: "acc", refresh_token: "rot" });
    }
    assert(u.includes("/me/top/artists?limit=10&time_range=medium_term"));
    return Response.json({ items: [] });
  });
  assertEquals(await exchangeCode("code123", ok), { access: "acc", refresh: "rot", scope: null });
  assert(sentBody.includes("grant_type=authorization_code") && sentBody.includes("code=code123"));
  assertEquals(await refreshAccess("old", ok), { access: "acc", refresh: "rot", scope: null }, "rotated refresh token surfaced");
  assertEquals(await topArtists("acc", ok), [], "zero listening history is a valid, empty result");

  const revoked = fakeFetch(() => Response.json({ error: "invalid_grant" }, { status: 400 }));
  await assertRejects(() => refreshAccess("old", revoked), ReauthRequired);
  const limited = fakeFetch(() => new Response("", { status: 429, headers: { "Retry-After": "12" } }));
  const err = await assertRejects(() => topArtists("acc", limited), SpotifyRateLimited);
  assertEquals((err as SpotifyRateLimited).retryAfter, 12);
  const expired = fakeFetch(() => new Response("", { status: 401 }));
  await assertRejects(() => topArtists("acc", expired), ReauthRequired);
});

Deno.test("music: top tracks and recently played, with old grants and empty history", async () => {
  const album = {
    images: [{ url: "https://i.scdn.co/image/a640", width: 640 }, { url: "https://i.scdn.co/image/a300", width: 300 }],
  };
  assertEquals(mapTrack({ id: "3n3Ppam7vgaVa1iaRUc9Lp", name: "Song", artists: [{ name: "A" }, { name: "B" }], album }), {
    id: "3n3Ppam7vgaVa1iaRUc9Lp",
    name: "Song",
    artists: ["A", "B"],
    image: "https://i.scdn.co/image/a300",
  });
  assertEquals(mapTrack({ id: "x", name: "bad id" }), null);
  assertEquals(mapTrack({ id: "3n3Ppam7vgaVa1iaRUc9Lp", name: "No art", artists: [] })!.image, null);

  const played = {
    items: [{ played_at: "2026-11-09T10:00:00.000Z", track: { id: "3n3Ppam7vgaVa1iaRUc9Lp", name: "Song", artists: [], album } }],
  };
  const full = fakeFetch((u) => u.includes("/recently-played") ? Response.json(played) : Response.json({ items: [] }));
  const r = await recentlyPlayed("acc", full);
  assertEquals(r[0].played_at, "2026-11-09T10:00:00.000Z");
  const all = await importAll("acc", full);
  assertEquals([all.artists.length, all.tracks.length, all.recent!.length], [0, 0, 1]);

  // Granted before the recently-played scope existed: Spotify answers 403.
  const oldGrant = fakeFetch((u) =>
    u.includes("/recently-played") ? new Response("", { status: 403 }) : Response.json({ items: [] })
  );
  await assertRejects(() => recentlyPlayed("acc", oldGrant), ScopeMissing);
  assertEquals((await importAll("acc", oldGrant)).recent, null, "recently played is optional");

  const expired = fakeFetch(() => new Response("", { status: 401 }));
  await assertRejects(() => importAll("acc", expired), ReauthRequired);
});

Deno.test("profile photos: approved at once unless flagged; selfies and the manual switch keep their rules", () => {
  const none = (k: string) => undefined as string | undefined;
  const manual = (k: string) => (k === "PROFILE_PHOTOS_MANUAL" ? "true" : undefined);
  const noProvider = { status: "pending" as const, labels: { provider: "none" } };
  const clean = { status: "approved" as const, labels: { provider: "openai" } };
  const flagged = { status: "pending" as const, labels: { provider: "openai", sexual: "0.45" } };
  const providerDown = { status: "pending" as const, labels: { provider: "openai", provider_error: "429" } };
  const explicit = { status: "rejected" as const, labels: { provider: "openai", sexual: "0.95" } };

  assertEquals(profilePhotoVerdict(noProvider, "photo", none).status, "approved", "no provider: automatic");
  assertEquals(profilePhotoVerdict(clean, "photo", none).status, "approved", "no objection: automatic");
  assertEquals(profilePhotoVerdict(flagged, "photo", none).status, "pending", "flagged goes to staff");
  assertEquals(profilePhotoVerdict(providerDown, "photo", none).status, "pending", "provider error goes to staff");
  assertEquals(profilePhotoVerdict(explicit, "photo", none).status, "rejected", "explicit stays rejected");
  assertEquals(profilePhotoVerdict(noProvider, "selfie", none).status, "pending", "selfies always wait for a person");
  assertEquals(profilePhotoVerdict(clean, "selfie", none).status, "approved", "selfie verdicts are not rewritten here");
  assertEquals(profilePhotoVerdict(noProvider, "photo", manual).status, "pending", "manual switch: waits");
  assertEquals(profilePhotoVerdict(clean, "photo", manual).status, "pending", "manual switch: even a clean photo waits");
  assertEquals(profilePhotoVerdict(explicit, "photo", manual).status, "rejected");
});

Deno.test("moderation: Azure Content Safety verdicts, request shape and fallback chain", async () => {
  // Severities (0, 2, 4, 6): swimwear-level passes, medium goes to a person, explicit is rejected.
  assertEquals(decideAzure({ Sexual: 0, Violence: 0, Hate: 0, SelfHarm: 0 }), "approved");
  assertEquals(decideAzure({ Sexual: 2 }), "approved", "low severity passes");
  assertEquals(decideAzure({ Sexual: 4 }), "rejected", "partial nudity is refused");
  assertEquals(decideAzure({ Violence: 4 }), "pending");
  assertEquals(decideAzure({ SelfHarm: 4 }), "pending");
  assertEquals(decideAzure({ Hate: 4 }), "pending");
  assertEquals(decideAzure({ Sexual: 6 }), "rejected");
  assertEquals(decideAzure({ Violence: 6 }), "rejected");
  assertEquals(decideAzure({}), "approved");
  assertEquals(rejectionReason({ sexual: "4" }).includes("nudity"), true);
  assertEquals(rejectionReason({ violence: "6" }).includes("violence"), true);
  assertEquals(rejectionReason({}).includes("isn't allowed"), true);

  // Only https Microsoft AI addresses are accepted.
  assertEquals(azureEndpoint("https://vouby.cognitiveservices.azure.com/"), "https://vouby.cognitiveservices.azure.com");
  assertEquals(azureEndpoint("https://x.cognitive.microsoft.com/path"), "https://x.cognitive.microsoft.com");
  assertEquals(azureEndpoint("http://vouby.cognitiveservices.azure.com"), null);
  assertEquals(azureEndpoint("https://evil.example.com"), null);
  assertEquals(azureEndpoint("not a url"), null);

  const img = new Uint8Array([1, 2, 3]);
  const base = { AZURE_CONTENT_SAFETY_ENDPOINT: "https://vouby.cognitiveservices.azure.com", AZURE_CONTENT_SAFETY_KEY: "az-secret" };
  const env = (extra: Record<string, string> = {}) => (k: string) => ({ ...base, ...extra } as Record<string, string>)[k];

  let url = "";
  let key = "";
  let body: Record<string, unknown> = {};
  const azure = (cats: { category: string; severity: number }[]) => async (u: string | URL | Request, init?: RequestInit) => {
    url = String(u);
    key = new Headers(init?.headers).get("Ocp-Apim-Subscription-Key") ?? "";
    body = JSON.parse(String(init?.body));
    return new Response(JSON.stringify({ categoriesAnalysis: cats }), { status: 200 });
  };
  const ok = await moderate(img, env(), azure([{ category: "Sexual", severity: 0 }, { category: "Violence", severity: 0 }]));
  assertEquals(ok.status, "approved");
  assertEquals(ok.labels.provider, "azure");
  assertEquals(url, "https://vouby.cognitiveservices.azure.com/contentsafety/image:analyze?api-version=2024-09-01");
  assertEquals(key, "az-secret");
  assert(!url.includes("az-secret") && !JSON.stringify(ok).includes("az-secret"), "key never in the url or the verdict");
  assertEquals((body.image as { content: string }).content, "AQID");
  assertEquals(body.outputType, "FourSeverityLevels");
  assertEquals((await moderate(img, env(), azure([{ category: "Sexual", severity: 4 }]))).status, "rejected");
  assertEquals((await moderate(img, env(), azure([{ category: "Sexual", severity: 6 }]))).status, "rejected");

  // Azure first: with all three configured the first call goes to Azure.
  const all = env({ OPENAI_API_KEY: "a", GOOGLE_VISION_API_KEY: "b" });
  await moderate(img, all, azure([]));
  assert(url.includes("cognitiveservices.azure.com"));

  // Free limit reached (429), a bad answer, or being offline: the next provider answers instead.
  const googleOk = async (u: string | URL | Request) => {
    url = String(u);
    return new Response(
      JSON.stringify({ responses: [{ safeSearchAnnotation: { adult: "VERY_UNLIKELY", racy: "UNLIKELY", violence: "VERY_UNLIKELY" } }] }),
      { status: 200 },
    );
  };
  const azureDownThenGoogle = (azureReply: () => Promise<Response>) => async (u: string | URL | Request, init?: RequestInit) => {
    if (String(u).includes("azure.com")) return await azureReply();
    return await googleOk(u);
  };
  const g = env({ GOOGLE_VISION_API_KEY: "b" });
  for (
    const reply of [
      async () => new Response("", { status: 429 }),
      async () => new Response("{}", { status: 200 }),
      async () => {
        throw new Error("offline");
      },
    ]
  ) {
    const v = await moderate(img, g, azureDownThenGoogle(reply));
    assertEquals(v.status, "approved");
    assertEquals(v.labels.provider, "google");
  }

  // Every provider failing waits for a person; nothing is approved blindly and nothing throws.
  const allDown = await moderate(img, g, async () => new Response("", { status: 500 }));
  assertEquals(allDown.status, "pending");
  assert(allDown.labels.provider_error);

  // Forcing a provider uses only that one; forcing one that is not configured falls back to the normal order.
  await moderate(img, env({ OPENAI_API_KEY: "a", MODERATION_PROVIDER: "openai" }), async (u) => {
    url = String(u);
    return new Response(JSON.stringify({ results: [{ category_scores: {}, categories: {} }] }), { status: 200 });
  });
  assert(url.includes("openai.com"));
  await moderate(img, env({ MODERATION_PROVIDER: "google" }), azure([]));
  assert(url.includes("azure.com"), "google is not configured, so the normal order applies");

  // A wrong endpoint address means Azure is treated as not configured.
  const bad = (k: string) => ({ AZURE_CONTENT_SAFETY_ENDPOINT: "https://evil.example.com", AZURE_CONTENT_SAFETY_KEY: "k" } as Record<string, string>)[k];
  assertEquals(await moderate(img, bad), { status: "pending", labels: { provider: "none" } });
});
