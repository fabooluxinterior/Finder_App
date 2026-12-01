// Pre-publication moderation. Runs on the sanitised image before it is
// encrypted and attached to a profile. Providers, tried in this order (or force
// exactly one with MODERATION_PROVIDER=azure|openai|google):
//   * Azure AI Content Safety (AZURE_CONTENT_SAFETY_ENDPOINT + AZURE_CONTENT_SAFETY_KEY) - free tier
//   * OpenAI Moderation (OPENAI_API_KEY)  - free to use, images supported
//   * Google Cloud Vision (GOOGLE_VISION_API_KEY) - SafeSearch
// A provider that errors (limit reached, down, bad answer) hands the image to
// the next configured one. With none set, or when every one fails, the image
// waits for manual review (never auto-approved, never lost). Secrets never
// reach a response, a label or a log line.
export type Verdict = { status: "approved" | "pending" | "rejected"; labels: Record<string, string> };

const rank: Record<string, number> = { UNKNOWN: 0, VERY_UNLIKELY: 1, UNLIKELY: 2, POSSIBLE: 3, LIKELY: 4, VERY_LIKELY: 5 };

/** Google SafeSearch likelihoods -> verdict. */
export function decide(s: Record<string, string>): Verdict["status"] {
  const r = (k: string) => rank[s[k] ?? "UNKNOWN"] ?? 0;
  if (r("adult") >= 4 || r("violence") >= 5 || r("racy") >= 5) return "rejected";
  if (r("adult") >= 3 || r("racy") >= 4 || r("violence") >= 4 || r("medical") >= 5) return "pending";
  return "approved";
}

/**
 * OpenAI moderation scores (0..1) -> verdict. Conservative: anything OpenAI
 * itself flags, or scores above our own lower bars, goes to a person; only
 * clearly explicit/graphic images are rejected outright. Ordinary swimwear and
 * shirtless photos score low on "sexual" and pass.
 */
export function decideOpenAI(scores: Record<string, number>, flagged: Record<string, boolean> = {}): Verdict["status"] {
  const s = (k: string) => scores[k] ?? 0;
  if (s("sexual/minors") >= 0.4 || s("sexual") >= 0.8 || s("violence/graphic") >= 0.8) return "rejected";
  if (
    s("sexual/minors") >= 0.05 || s("sexual") >= 0.3 || s("violence/graphic") >= 0.3 || s("violence") >= 0.6 ||
    s("self-harm") >= 0.5 || s("hate") >= 0.7 ||
    flagged["sexual"] || flagged["sexual/minors"] || flagged["violence/graphic"] || flagged["violence"] || flagged["self-harm"]
  ) return "pending";
  return "approved";
}

/**
 * Azure AI Content Safety severities (0, 2, 4, 6 with "FourSeverityLevels") -> verdict. Conservative like the others:
 * sexual content at severity 4 or more (nudity, partial nudity, explicit) and graphic violence (6) are rejected outright;
 * medium violence, self-harm or hate (4) goes to a person; ordinary swimwear and shirtless photos score low and pass.
 */
export function decideAzure(sev: Record<string, number>): Verdict["status"] {
  const v = (k: string) => sev[k] ?? 0;
  if (v("Sexual") >= 4 || v("Violence") >= 6) return "rejected"; // nudity / partial nudity (4) and explicit (6)
  if (v("Violence") >= 4 || v("SelfHarm") >= 4 || v("Hate") >= 4) return "pending";
  return "approved";
}

export type Env = (name: string) => string | undefined;

function base64(image: Uint8Array): string {
  let content = "";
  for (let i = 0; i < image.length; i += 0x8000) content += String.fromCharCode(...image.subarray(i, i + 0x8000));
  return btoa(content);
}

async function openAI(image: Uint8Array, key: string, f: typeof fetch): Promise<Verdict> {
  const res = await f("https://api.openai.com/v1/moderations", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      model: "omni-moderation-latest",
      input: [{ type: "image_url", image_url: { url: `data:image/webp;base64,${base64(image)}` } }],
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) {
    await res.body?.cancel();
    return { status: "pending", labels: { provider: "openai", provider_error: String(res.status) } };
  }
  const r = (await res.json())?.results?.[0];
  if (!r || typeof r.category_scores !== "object") {
    return { status: "pending", labels: { provider: "openai", provider_error: "bad_response" } };
  }
  const scores = r.category_scores as Record<string, number>;
  const status = decideOpenAI(scores, (r.categories ?? {}) as Record<string, boolean>);
  const labels: Record<string, string> = { provider: "openai" };
  for (const k of ["sexual", "sexual/minors", "violence", "violence/graphic", "self-harm", "hate"]) {
    if (typeof scores[k] === "number") labels[k] = scores[k].toFixed(3);
  }
  return { status, labels };
}

/** The endpoint is a server secret, but it must still be https and a Microsoft AI services address. */
export function azureEndpoint(raw: string): string | null {
  try {
    const u = new URL(raw.trim());
    const host = u.hostname.toLowerCase();
    if (u.protocol !== "https:") return null;
    if (!host.endsWith(".cognitiveservices.azure.com") && !host.endsWith(".cognitive.microsoft.com")) return null;
    return `https://${host}`;
  } catch (_) {
    return null;
  }
}

async function azureContentSafety(image: Uint8Array, endpoint: string, key: string, f: typeof fetch): Promise<Verdict> {
  const res = await f(`${endpoint}/contentsafety/image:analyze?api-version=2024-09-01`, {
    method: "POST",
    headers: { "Ocp-Apim-Subscription-Key": key, "Content-Type": "application/json" },
    body: JSON.stringify({
      image: { content: base64(image) },
      categories: ["Hate", "SelfHarm", "Sexual", "Violence"],
      outputType: "FourSeverityLevels",
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) {
    await res.body?.cancel();
    // 429 / 403 also covers "free monthly limit reached": the next provider (or a person) takes over.
    return { status: "pending", labels: { provider: "azure", provider_error: String(res.status) } };
  }
  const list = (await res.json())?.categoriesAnalysis;
  if (!Array.isArray(list)) return { status: "pending", labels: { provider: "azure", provider_error: "bad_response" } };
  const sev: Record<string, number> = {};
  for (const c of list) if (typeof c?.category === "string" && typeof c?.severity === "number") sev[c.category] = c.severity;
  const labels: Record<string, string> = { provider: "azure" };
  for (const [k, v] of Object.entries(sev)) labels[k.toLowerCase()] = String(v);
  return { status: decideAzure(sev), labels };
}

async function googleVision(image: Uint8Array, key: string, f: typeof fetch): Promise<Verdict> {
  const res = await f("https://vision.googleapis.com/v1/images:annotate", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Goog-Api-Key": key },
    body: JSON.stringify({ requests: [{ image: { content: base64(image) }, features: [{ type: "SAFE_SEARCH_DETECTION" }] }] }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) {
    await res.body?.cancel();
    return { status: "pending", labels: { provider: "google", provider_error: String(res.status) } };
  }
  const body = await res.json();
  const labels = body?.responses?.[0]?.safeSearchAnnotation ?? {};
  return { status: decide(labels), labels: { provider: "google", ...labels } };
}

/**
 * Closed-beta switch: with no moderation provider set, photos are approved
 * straight away until the date in MODERATION_AUTO_APPROVE_UNTIL (YYYY-MM-DD,
 * end of that day, UTC). It expires by itself, so it can't be left on by
 * accident; a configured provider always takes over from it.
 */
export function betaAutoApproveActive(env: Env, now: Date = new Date()): boolean {
  const v = (env("MODERATION_AUTO_APPROVE_UNTIL") ?? "").trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const end = Date.parse(`${v}T23:59:59Z`);
  return Number.isFinite(end) && now.getTime() <= end;
}

/**
 * Profile photos are approved automatically so people never wait: approved when the safety check has no objection,
 * also when no moderation provider is configured (then only the format and decode checks apply). A photo the provider
 * flagged, or any provider error, goes to staff; an explicit photo is rejected; verification selfies never change here
 * (they always go to a person). `PROFILE_PHOTOS_MANUAL=true` turns it back: every profile photo then waits for staff.
 */
export function profilePhotoVerdict(v: Verdict, kind: string, env: Env): Verdict {
  if (kind === "selfie" || v.status === "rejected") return v;
  const manual = (env("PROFILE_PHOTOS_MANUAL") ?? "").trim().toLowerCase() === "true";
  if (manual) return v.status === "approved" ? { status: "pending", labels: { ...v.labels, review: "manual_setting" } } : v;
  if (v.status === "pending" && v.labels.provider === "none") return { status: "approved", labels: { provider: "auto_approve" } };
  return v;
}

export async function moderate(
  image: Uint8Array,
  env: Env = (k) => Deno.env.get(k),
  f: typeof fetch = fetch,
): Promise<Verdict> {
  const openaiKey = (env("OPENAI_API_KEY") ?? "").trim();
  const googleKey = (env("GOOGLE_VISION_API_KEY") ?? "").trim();
  const azureKey = (env("AZURE_CONTENT_SAFETY_KEY") ?? "").trim();
  const azureUrl = azureEndpoint(env("AZURE_CONTENT_SAFETY_ENDPOINT") ?? "");
  const forced = (env("MODERATION_PROVIDER") ?? "").trim().toLowerCase();
  const configured = [
    ...(azureKey && azureUrl ? ["azure"] : []),
    ...(openaiKey ? ["openai"] : []),
    ...(googleKey ? ["google"] : []),
  ];
  // Forcing a provider that is not configured falls back to the normal order.
  const order = configured.includes(forced) ? [forced] : configured;
  if (order.length === 0) return { status: "pending", labels: { provider: "none" } };

  let last: Verdict = { status: "pending", labels: { provider: "none" } };
  for (const provider of order) {
    try {
      const v = provider === "azure"
        ? await azureContentSafety(image, azureUrl!, azureKey, f)
        : provider === "openai"
        ? await openAI(image, openaiKey, f)
        : await googleVision(image, googleKey, f);
      // A real answer ends the chain; an error hands the image to the next provider.
      if (!v.labels.provider_error) return v;
      last = v;
    } catch (_) {
      // Network error or timeout: try the next provider, otherwise a person reviews it instead of the upload failing.
      last = { status: "pending", labels: { provider, provider_error: "unreachable" } };
    }
  }
  return last;
}

/** Plain reason shown to the person whose photo was refused, from the stored safety labels. */
export function rejectionReason(labels: Record<string, string>): string {
  const n = (k: string) => Number(labels[k] ?? 0);
  if (n("sexual") >= 4) return "This photo contains nudity or sexual content, so it can't be used on Vouby. Please choose a different photo.";
  if (n("violence") >= 6) return "This photo contains graphic violence, so it can't be used on Vouby. Please choose a different photo.";
  return "This photo isn't allowed on Vouby. Please choose a different photo.";
}
