// ZEGOCLOUD "token04" (server-side authentication token), generated here so the
// ServerSecret never reaches the app. Format (from ZEGOCLOUD's server assistant):
//   "04" + base64( expire:int64-BE | ivLen:uint16-BE | iv | cipherLen:uint16-BE | cipher )
//   cipher = AES-128/192/256-CBC (PKCS7) of the JSON {app_id,user_id,nonce,ctime,expire,payload}
//   key    = the ServerSecret's bytes (32 chars -> AES-256), iv = 16 random characters.
// The secret and the token are never logged.

const enc = new TextEncoder();

export interface ZegoTokenInput {
  appId: number;
  userId: string;
  secret: string; // 16, 24 or 32 bytes
  ttlSeconds: number;
  payload?: string;
  nowSeconds?: number; // tests
  nonce?: number; // tests
  iv?: string; // tests (16 chars)
}

const IV_CHARS = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";

function randomIv(): string {
  const r = crypto.getRandomValues(new Uint8Array(16));
  return Array.from(r, (b) => IV_CHARS[b % IV_CHARS.length]).join("");
}

export async function generateToken04(i: ZegoTokenInput): Promise<string> {
  const keyBytes = enc.encode(i.secret);
  if (![16, 24, 32].includes(keyBytes.length)) throw new Error("bad_secret");
  if (!Number.isInteger(i.appId) || i.appId <= 0) throw new Error("bad_app_id");
  if (!i.userId || i.userId.length > 64) throw new Error("bad_user_id");
  if (!(i.ttlSeconds > 0)) throw new Error("bad_ttl");
  const now = i.nowSeconds ?? Math.floor(Date.now() / 1000);
  const expire = now + Math.floor(i.ttlSeconds);
  const nonce = i.nonce ?? crypto.getRandomValues(new Int32Array(1))[0];
  const iv = i.iv ?? randomIv();
  if (iv.length !== 16) throw new Error("bad_iv");
  const content = JSON.stringify({
    app_id: i.appId,
    user_id: i.userId,
    nonce,
    ctime: now,
    expire,
    payload: i.payload ?? "",
  });
  const key = await crypto.subtle.importKey("raw", keyBytes, { name: "AES-CBC" }, false, ["encrypt"]);
  const cipher = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-CBC", iv: enc.encode(iv) }, key, enc.encode(content)));
  const out = new Uint8Array(8 + 2 + 16 + 2 + cipher.length);
  const dv = new DataView(out.buffer);
  dv.setBigInt64(0, BigInt(expire), false);
  dv.setUint16(8, 16, false);
  out.set(enc.encode(iv), 10);
  dv.setUint16(26, cipher.length, false);
  out.set(cipher, 28);
  let bin = "";
  for (const b of out) bin += String.fromCharCode(b);
  return "04" + btoa(bin);
}
