import { assert, assertEquals } from "jsr:@std/assert@1";
import { presence, SERVICES, validate } from "../config_status.ts";

const SECRET = "sk_live_super_secret_value_1234567890";
const full: Record<string, string> = {
  SUPABASE_URL: "https://x.supabase.co", SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: SECRET,
  MEDIA_KEKS: SECRET, MEDIA_KEK_ACTIVE: "k1", SPOTIFY_CLIENT_ID: "3315a3d3e8c349689a8c5f00dad3cc2e",
  SPOTIFY_CLIENT_SECRET: SECRET, SPOTIFY_REDIRECT_URI: "https://x.supabase.co/functions/v1/music-callback",
  REVENUECAT_WEBHOOK_AUTH: SECRET, GOOGLE_VISION_API_KEY: SECRET, ALLOWED_ORIGINS: "https://admin.example.com",
};

Deno.test("config status: reports missing names, never values", () => {
  const env = (k: string) => (k === "REVENUECAT_WEBHOOK_AUTH" ? undefined : full[k]);
  const p = presence(env);
  assertEquals(p.length, SERVICES.length);
  const rc = p.find((s) => s.service === "revenuecat")!;
  assertEquals(rc.configured, false);
  assertEquals(rc.missing, ["REVENUECAT_WEBHOOK_AUTH"]);
  assert(!JSON.stringify(p).includes(SECRET), "no secret in the report");
  assert(!JSON.stringify(p).includes("3315a3d3"), "no values at all");
  // Spotify is switched off: it is not listed and never checked.
  assertEquals(p.some((s) => s.service === "spotify"), false);
});

Deno.test("config status: validation is live and leak-free", async () => {
  const env = (k: string) => full[k];
  let called = false;
  const spotify = await validate("spotify", env, { fetch: async () => { called = true; return new Response("{}"); } });
  assertEquals(spotify.valid, false);
  assertEquals(called, false, "Spotify is never contacted");
  assertEquals((await validate("media_keys", env, { mediaRoundtrip: async () => true })).valid, true);
  assertEquals((await validate("media_keys", env, { mediaRoundtrip: async () => false })).valid, false);
  assertEquals((await validate("revenuecat", (k) => (k === "REVENUECAT_WEBHOOK_AUTH" ? "short" : full[k]))).valid, false);
  assertEquals((await validate("cors", (k) => (k === "ALLOWED_ORIGINS" ? "http://insecure.example" : full[k]))).valid, false);
});
