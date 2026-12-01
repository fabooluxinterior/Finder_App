import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { generateToken04 } from "../zego_token.ts";

const secret = "0123456789abcdef0123456789abcdef";

Deno.test("zego token04: layout decrypts back to the claims", async () => {
  const t = await generateToken04({
    appId: 123456789,
    userId: "u-1",
    secret,
    ttlSeconds: 3600,
    nowSeconds: 1_800_000_000,
    nonce: 42,
    iv: "abcdefghijklmnop",
  });
  assert(t.startsWith("04"));
  const bin = Uint8Array.from(atob(t.slice(2)), (c) => c.charCodeAt(0));
  const dv = new DataView(bin.buffer);
  assertEquals(Number(dv.getBigInt64(0, false)), 1_800_003_600);
  assertEquals(dv.getUint16(8, false), 16);
  assertEquals(new TextDecoder().decode(bin.slice(10, 26)), "abcdefghijklmnop");
  const len = dv.getUint16(26, false);
  assertEquals(bin.length, 28 + len);
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "AES-CBC" }, false, ["decrypt"]);
  const plain = new TextDecoder().decode(
    await crypto.subtle.decrypt({ name: "AES-CBC", iv: bin.slice(10, 26) }, key, bin.slice(28)),
  );
  assertEquals(JSON.parse(plain), {
    app_id: 123456789,
    user_id: "u-1",
    nonce: 42,
    ctime: 1_800_000_000,
    expire: 1_800_003_600,
    payload: "",
  });
});

Deno.test("zego token04: bad inputs are refused and each token differs", async () => {
  const base = { appId: 1, userId: "u", secret, ttlSeconds: 60 };
  await assertRejects(() => generateToken04({ ...base, secret: "short" }));
  await assertRejects(() => generateToken04({ ...base, appId: 0 }));
  await assertRejects(() => generateToken04({ ...base, userId: "" }));
  await assertRejects(() => generateToken04({ ...base, ttlSeconds: 0 }));
  assert((await generateToken04(base)) !== (await generateToken04(base)), "random iv and nonce");
});
