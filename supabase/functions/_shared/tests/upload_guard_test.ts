import { assert, assertEquals, assertThrows } from "jsr:@std/assert@1";
import { crc32, guardConfig, inspectUpload, UploadRejected } from "../upload_guard.ts";
import { builtinScan, EICAR, scanUpload } from "../malware.ts";

const cfg = guardConfig(() => undefined);
const enc = (s: string) => new TextEncoder().encode(s);
const cat = (...p: Uint8Array[]) => {
  const out = new Uint8Array(p.reduce((n, x) => n + x.length, 0));
  let o = 0;
  for (const x of p) {
    out.set(x, o);
    o += x.length;
  }
  return out;
};

function pngChunk(type: string, data: Uint8Array) {
  const body = cat(enc(type), data);
  const out = new Uint8Array(12 + data.length);
  const v = new DataView(out.buffer);
  v.setUint32(0, data.length);
  out.set(body, 4);
  v.setUint32(8 + data.length, crc32(body));
  return out;
}
function png(w = 300, h = 300, extra: Uint8Array[] = []) {
  const ihdr = new Uint8Array(13);
  const v = new DataView(ihdr.buffer);
  v.setUint32(0, w);
  v.setUint32(4, h);
  ihdr.set([8, 2, 0, 0, 0], 8);
  return cat(
    new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    pngChunk("IHDR", ihdr),
    ...extra,
    pngChunk("IDAT", new Uint8Array([0x78, 0x9c, 0x63, 0, 0, 0, 2, 0, 1])),
    pngChunk("IEND", new Uint8Array(0)),
  );
}
function jpeg(w = 300, h = 300, app: Uint8Array = new Uint8Array(0), tail: Uint8Array = new Uint8Array(0)) {
  const sof = new Uint8Array([0xff, 0xc0, 0, 11, 8, h >> 8, h & 255, w >> 8, w & 255, 1, 1, 0x11, 0]);
  const appSeg = app.length ? cat(new Uint8Array([0xff, 0xe1, (app.length + 2) >> 8, (app.length + 2) & 255]), app) : app;
  const sos = new Uint8Array([0xff, 0xda, 0, 8, 1, 1, 0, 0, 63, 0]);
  return cat(
    new Uint8Array([0xff, 0xd8]),
    appSeg,
    sof,
    sos,
    new Uint8Array([1, 2, 3, 0xff, 0x00, 4]),
    new Uint8Array([0xff, 0xd9]),
    tail,
  );
}
const run = (b: Uint8Array, ext: string, mime?: string) => inspectUpload(b, { ext, mime, cfg });
const code = (fn: () => unknown) => {
  try {
    fn();
  } catch (e) {
    return e instanceof UploadRejected ? e.code : "other";
  }
  return "accepted";
};

Deno.test("guard: valid JPG and PNG are accepted (extension, MIME and content agree)", () => {
  assertEquals(run(jpeg(), "jpg", "image/jpeg").kind, "jpeg");
  assertEquals(run(png(), "png", "image/png").kind, "png");
  assertEquals(run(jpeg(), "jpeg").width, 300);
});

Deno.test("guard: other formats are refused, whatever the name", () => {
  assertEquals(code(() => run(enc("%PDF-1.7 hello"), "jpg")), "unsupported_format");
  assertEquals(code(() => run(enc('<svg xmlns="http://www.w3.org/2000/svg"></svg>'), "png")), "security_threat"); // svg: markup refused
  assertEquals(code(() => run(enc("GIF89a....."), "png")), "unsupported_format");
  assertEquals(code(() => run(cat(new Uint8Array([0x50, 0x4b, 3, 4]), new Uint8Array(50)), "jpg")), "security_threat"); // zip
  assertEquals(code(() => run(cat(new Uint8Array([0x4d, 0x5a, 0x90, 0]), new Uint8Array(50)), "jpg")), "security_threat"); // exe as jpg
  assertEquals(code(() => run(enc("<html><script>alert(1)</script></html>"), "png")), "security_threat"); // html as png
  assertEquals(code(() => run(enc("<?php system($_GET['c']); ?>"), "jpg")), "security_threat");
  assertEquals(code(() => run(new Uint8Array(0), "jpg")), "invalid_image");
});

Deno.test("guard: extension or MIME that disagrees with the content is refused", () => {
  assertEquals(code(() => run(png(), "jpg")), "invalid_image");
  assertEquals(code(() => run(jpeg(), "png")), "invalid_image");
  assertEquals(code(() => run(jpeg(), "jpg", "image/png")), "invalid_image");
  assertEquals(code(() => run(jpeg(), "jpg", "text/html")), "invalid_image");
});

function webp(w = 300, h = 300, extra: Uint8Array[] = [], tail: Uint8Array = new Uint8Array(0)) {
  const chunk = (t: string, d: Uint8Array) => {
    const pad = d.length & 1 ? 1 : 0;
    const out = new Uint8Array(8 + d.length + pad);
    out.set(enc(t));
    new DataView(out.buffer).setUint32(4, d.length, true);
    out.set(d, 8);
    return out;
  };
  const vp8x = new Uint8Array(10);
  vp8x[4] = (w - 1) & 255, vp8x[5] = ((w - 1) >> 8) & 255, vp8x[7] = (h - 1) & 255, vp8x[8] = ((h - 1) >> 8) & 255;
  const body = cat(enc("WEBP"), chunk("VP8X", vp8x), ...extra, chunk("VP8 ", new Uint8Array(30)));
  const head = new Uint8Array(8);
  head.set(enc("RIFF"));
  new DataView(head.buffer).setUint32(4, body.length, true);
  return cat(head, body, tail);
}

Deno.test("guard: WebP is accepted and checked like the others", () => {
  assertEquals(run(webp(), "webp", "image/webp").kind, "webp");
  assertEquals(run(webp(), "webp", "image/webp").width, 300);
  assertEquals(code(() => run(webp(), "png")), "invalid_image"); // wrong extension
  assertEquals(code(() => run(webp(30000, 30000), "webp")), "too_large");
  const chunk = (t: string, d: Uint8Array) => cat(enc(t), new Uint8Array([d.length & 255, 0, 0, 0]), d);
  assertEquals(code(() => run(webp(300, 300, [chunk("EXIF", enc("<?php system($_GET[1]);?>"))]), "webp")), "security_threat");
  assertEquals(code(() => run(webp(300, 300, [], new Uint8Array([0x50, 0x4b, 3, 4, 0, 0])), "webp")), "security_threat");
  assertEquals(code(() => run(webp().slice(0, 40), "webp")), "invalid_image");
});

Deno.test("guard: size and pixel limits come from the header, before any decode", () => {
  const big = new Uint8Array(6 * 1024 * 1024);
  big.set([0xff, 0xd8, 0xff]);
  assertEquals(code(() => run(big, "jpg")), "too_large");
  assertEquals(code(() => run(png(30000, 30000), "png")), "too_large"); // a few hundred bytes that claim 900 MP
  assertEquals(code(() => run(jpeg(9000, 9000), "jpg")), "too_large"); // 81 MP
  assertEquals(guardConfig((k) => (k === "UPLOAD_MAX_BYTES" ? "1000000" : undefined)).maxBytes, 1000000);
  assertEquals(guardConfig((k) => (k === "UPLOAD_MAX_BYTES" ? "999999999" : undefined)).maxBytes, 5 * 1024 * 1024); // out of range: default
});

Deno.test("guard: corrupted and truncated files are refused", () => {
  assertEquals(code(() => run(png().slice(0, 40), "png")), "invalid_image");
  const badCrc = png();
  badCrc[badCrc.length - 20] ^= 0xff;
  assertEquals(code(() => run(badCrc, "png")), "invalid_image");
  assertEquals(code(() => run(jpeg().slice(0, 30), "jpg")), "invalid_image");
  assertEquals(code(() => run(cat(new Uint8Array([0xff, 0xd8, 0xff]), new Uint8Array(40).fill(7)), "jpg")), "invalid_image");
});

Deno.test("guard: polyglots (an image with another file hidden in it) are refused", () => {
  const zip = cat(new Uint8Array([0x50, 0x4b, 3, 4]), new Uint8Array(40));
  assertEquals(code(() => run(cat(jpeg(), zip), "jpg")), "security_threat"); // jpeg + zip
  assertEquals(code(() => run(cat(png(), enc("<html><script>x</script>")), "png")), "security_threat"); // png + html
  assertEquals(code(() => run(jpeg(300, 300, enc("Exif\0\0<?php eval($_POST[1]);?>")), "jpg")), "security_threat"); // php in EXIF
  assertEquals(
    code(() => run(png(300, 300, [pngChunk("tEXt", enc("Comment\0<script>alert(1)</script>"))]), "png")),
    "security_threat",
  );
  assertEquals(code(() => run(cat(jpeg(), new Uint8Array([0x7f, 0x45, 0x4c, 0x46, 1, 1])), "jpg")), "security_threat"); // elf
  // Harmless extra bytes after the image (some phones add them) are tolerated and dropped by the re-encode.
  assertEquals(run(cat(jpeg(), new Uint8Array(20).fill(9)), "jpg").trailing, 20);
});

Deno.test("guard: hostile metadata is fine as data but filenames never matter", () => {
  // A long, odd comment is just bytes; nothing in the guard reads or uses a file name.
  assertEquals(run(jpeg(300, 300, enc("Exif\0\0../../etc/passwd \u0000 ' OR 1=1 --")), "jpg").kind, "jpeg");
});

Deno.test("malware: the EICAR test file is caught by the built-in layer, with no scanner needed", async () => {
  const eicar = cat(jpeg(), enc(EICAR));
  assertEquals(builtinScan(eicar), "infected");
  assertEquals((await scanUpload(eicar, () => undefined)).status, "infected");
  assertEquals(builtinScan(jpeg()), "clean");
});

Deno.test("malware: not configured, down or unclear is 'unavailable', never clean", async () => {
  const env = (k: string) => ({ CLAMAV_URL: "https://scan.example.com/scan", CLAMAV_TOKEN: "tok" }[k]);
  assertEquals((await scanUpload(jpeg(), () => undefined)).status, "unavailable");
  assertEquals((await scanUpload(jpeg(), (k) => (k === "CLAMAV_URL" ? "http://insecure" : "t"))).status, "unavailable");
  const ans = (body: unknown, status = 200) => async () => new Response(JSON.stringify(body), { status });
  assertEquals((await scanUpload(jpeg(), env, ans({ status: "clean" }))).status, "clean");
  assertEquals((await scanUpload(jpeg(), env, ans({ status: "infected" }))).status, "infected");
  assertEquals((await scanUpload(jpeg(), env, ans({ status: "error" }))).status, "unavailable");
  assertEquals((await scanUpload(jpeg(), env, ans({}, 500))).status, "unavailable");
  assertEquals((await scanUpload(jpeg(), env, () => Promise.reject(new Error("down")))).status, "unavailable");
  let auth = "";
  await scanUpload(jpeg(), env, async (_u, init) => {
    auth = String((init?.headers as Record<string, string>).Authorization);
    return new Response('{"status":"clean"}');
  });
  assertEquals(auth, "Bearer tok");
  assert(!JSON.stringify(await scanUpload(jpeg(), env, ans({ status: "clean" }))).includes("tok"));
});

Deno.test("guard: a real phone photo with EXIF and GPS passes; the fake one fails; the whole chain then re-encodes it", async () => {
  const dir = new URL(".", import.meta.url);
  const real = await Deno.readFile(new URL("gps.jpg", dir));
  const ok = inspectUpload(real, { ext: "jpg", mime: "image/jpeg", cfg });
  assertEquals(ok.kind, "jpeg");
  const fake = await Deno.readFile(new URL("fake.jpg", dir));
  assertThrows(() => inspectUpload(fake, { ext: "jpg", mime: "image/jpeg", cfg }), UploadRejected);
  const { sanitizeImage } = await import("../image.ts");
  const out = await sanitizeImage(real);
  assert(!new TextDecoder("latin1").decode(out.webp).includes("SecretPhone"), "metadata is gone from the stored file");
});

Deno.test("moderation: thresholds are configurable and safe values cannot lock everything out", async () => {
  const { decideOpenAI, sexualThresholds } = await import("../moderation.ts");
  assertEquals(sexualThresholds(() => undefined), { reject: 0.8, review: 0.3 });
  const t = sexualThresholds((k) => ({ MODERATION_REJECT_SEXUAL: "0.6", MODERATION_REVIEW_SEXUAL: "0.2" }[k]));
  assertEquals(t, { reject: 0.6, review: 0.2 });
  assertEquals(decideOpenAI({ sexual: 0.65 }, {}, t), "rejected");
  assertEquals(decideOpenAI({ sexual: 0.65 }), "pending"); // default bars: uncertain goes to a person
  assertEquals(decideOpenAI({ sexual: 0.01, violence: 0.0 }), "approved"); // everyday photo
  assertEquals(sexualThresholds((k) => ({ MODERATION_REJECT_SEXUAL: "0.2", MODERATION_REVIEW_SEXUAL: "0.5" }[k])), {
    reject: 0.8,
    review: 0.3,
  });
  assertEquals(sexualThresholds((k) => ({ MODERATION_REJECT_SEXUAL: "abc" }[k])).reject, 0.8);
});
