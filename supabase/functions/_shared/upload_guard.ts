// First line of defence for every uploaded image. Pure functions, no I/O, so each rule is unit-tested.
// Runs on the untrusted bytes BEFORE anything decodes them:
//   * only JPEG, PNG and WebP are accepted; whatever arrives is decoded and stored as a new WebP;
//   * the real format comes from the magic bytes; the file extension and the storage MIME type must agree with it;
//   * size and pixel limits are read from the header, so a decompression bomb is refused before it is decoded;
//   * the container is walked (PNG chunks with CRC, JPEG segments) so a malformed file or one with data hidden after the
//     image (a "polyglot": JPEG+ZIP, PNG+HTML, ...) is caught;
//   * executable, archive, script and document signatures are refused wherever they hide.
// The original file name is never used for anything.
export type GuardCode = "unsupported_format" | "too_large" | "invalid_image" | "security_threat";

export class UploadRejected extends Error {
  constructor(public readonly code: GuardCode, message: string) {
    super(message);
  }
}

export type Env = (name: string) => string | undefined;

export interface GuardConfig {
  maxBytes: number;
  maxSide: number;
  maxPixels: number;
}

const num = (v: string | undefined, d: number, lo: number, hi: number) => {
  const n = Number((v ?? "").trim());
  return Number.isFinite(n) && n >= lo && n <= hi ? Math.floor(n) : d;
};

export function guardConfig(env: Env): GuardConfig {
  return {
    maxBytes: num(env("UPLOAD_MAX_BYTES"), 5 * 1024 * 1024, 50_000, 8 * 1024 * 1024),
    maxSide: num(env("UPLOAD_MAX_SIDE"), 12_000, 200, 30_000),
    maxPixels: num(env("UPLOAD_MAX_PIXELS"), 25_000_000, 40_000, 40_000_000),
  };
}

export type ImageKind = "jpeg" | "png" | "webp";

const ascii = (b: Uint8Array, at: number, n: number) => String.fromCharCode(...b.subarray(at, at + n));
const has = (b: Uint8Array, at: number, sig: number[]) => at + sig.length <= b.length && sig.every((v, i) => b[at + i] === v);

export function sniffKind(b: Uint8Array): ImageKind | null {
  if (has(b, 0, [0xff, 0xd8, 0xff])) return "jpeg";
  if (has(b, 0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) return "png";
  if (b.length > 16 && ascii(b, 0, 4) === "RIFF" && ascii(b, 8, 4) === "WEBP") return "webp";
  return null;
}

const enc = (s: string) => Array.from(s, (c) => c.charCodeAt(0));
const SCRIPT_MARKERS = ["<?php", "<script", "<html", "<!doctype html", "javascript:", "<iframe", "<body", "<svg"].map(enc);
const BINARY_MARKERS = [
  [0x50, 0x4b, 0x03, 0x04], // zip / apk / jar / docx
  [0x50, 0x4b, 0x05, 0x06],
  [0x7f, 0x45, 0x4c, 0x46], // ELF
  [0x4d, 0x5a, 0x90, 0x00], // Windows executable header
  [0x52, 0x61, 0x72, 0x21, 0x1a], // rar
  [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c], // 7z
  enc("%PDF-"),
  [0xca, 0xfe, 0xba, 0xbe], // java class / fat mach-o
  [0x64, 0x65, 0x78, 0x0a, 0x30, 0x33], // dex
];

function indexOfSeq(hay: Uint8Array, needle: number[], from = 0, lowerCase = false): number {
  outer: for (let i = from; i + needle.length <= hay.length; i++) {
    for (let j = 0; j < needle.length; j++) {
      let c = hay[i + j];
      if (lowerCase && c >= 0x41 && c <= 0x5a) c += 32;
      if (c !== needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

/** Does this region (never the compressed pixel data) contain something that is not image metadata? */
export function findDangerous(region: Uint8Array): string | null {
  if (has(region, 0, [0x4d, 0x5a]) || has(region, 0, [0x23, 0x21])) return "executable";
  for (const sig of BINARY_MARKERS) if (indexOfSeq(region, sig) >= 0) return "embedded_binary";
  for (const sig of SCRIPT_MARKERS) if (indexOfSeq(region, sig, 0, true) >= 0) return "embedded_script";
  return null;
}

let crcTable: Uint32Array | null = null;
export function crc32(b: Uint8Array): number {
  if (!crcTable) {
    crcTable = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      crcTable[n] = c >>> 0;
    }
  }
  let c = 0xffffffff;
  for (let i = 0; i < b.length; i++) c = crcTable[(c ^ b[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

const SUPPORTED = "Only JPG, PNG and WebP images are supported.";
const bad = (msg = "The file could not be read as an image.") => new UploadRejected("invalid_image", msg);
const threat = (why: string) => new UploadRejected("security_threat", `Hidden content refused (${why}).`);

export interface Inspected {
  kind: ImageKind;
  width: number;
  height: number;
  /** Bytes found after the end of the image (dropped by the re-encode). 0 for a clean file. */
  trailing: number;
}

function inspectPng(b: Uint8Array): { width: number; height: number; trailing: number } {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  let i = 8;
  let width = 0, height = 0, sawIdat = false, sawIend = false, chunks = 0;
  while (i + 12 <= b.length && !sawIend) {
    if (++chunks > 4096) throw bad();
    const len = v.getUint32(i);
    const type = ascii(b, i + 4, 4);
    if (!/^[A-Za-z]{4}$/.test(type) || len > b.length || i + 12 + len > b.length) throw bad();
    const data = b.subarray(i + 8, i + 8 + len);
    if (crc32(b.subarray(i + 4, i + 8 + len)) !== v.getUint32(i + 8 + len)) throw bad();
    if (chunks === 1) {
      if (type !== "IHDR" || len !== 13) throw bad();
      width = v.getUint32(i + 8);
      height = v.getUint32(i + 12);
    } else if (type === "IHDR") throw bad();
    if (type === "IDAT") sawIdat = true;
    else if (type !== "IEND") {
      const why = findDangerous(data);
      if (why) throw threat(why);
    }
    if (type === "IEND") sawIend = true;
    i += 12 + len;
  }
  if (!sawIdat || !sawIend || width < 1 || height < 1) throw bad();
  const trailing = b.length - i;
  if (trailing > 0) {
    const why = findDangerous(b.subarray(i));
    if (why) throw threat(why);
  }
  return { width, height, trailing };
}

function inspectWebp(b: Uint8Array): { width: number; height: number; trailing: number } {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  const riffEnd = 8 + v.getUint32(4, true);
  if (riffEnd > b.length || riffEnd < 20) throw bad();
  let i = 12, width = 0, height = 0, chunks = 0;
  while (i + 8 <= riffEnd) {
    if (++chunks > 4096) throw bad();
    const type = ascii(b, i, 4);
    const size = v.getUint32(i + 4, true);
    const end = i + 8 + size + (size & 1);
    if (end > riffEnd) throw bad();
    const d = i + 8;
    if (type === "VP8X" && size >= 10) {
      width = 1 + (b[d + 4] | (b[d + 5] << 8) | (b[d + 6] << 16));
      height = 1 + (b[d + 7] | (b[d + 8] << 8) | (b[d + 9] << 16));
    } else if (type === "VP8 " && width === 0 && size >= 10) {
      width = (b[d + 6] | (b[d + 7] << 8)) & 0x3fff;
      height = (b[d + 8] | (b[d + 9] << 8)) & 0x3fff;
    } else if (type === "VP8L" && width === 0 && size >= 5) {
      const bits = b[d + 1] | (b[d + 2] << 8) | (b[d + 3] << 16) | (b[d + 4] << 24);
      width = (bits & 0x3fff) + 1;
      height = ((bits >>> 14) & 0x3fff) + 1;
    } else if (!["ALPH", "VP8 ", "VP8L", "VP8X", "ANIM", "ANMF"].includes(type)) {
      // EXIF, XMP, ICC and unknown chunks are dropped by the re-encode; nothing executable may hide in them.
      const why = findDangerous(b.subarray(d, d + size));
      if (why) throw threat(why);
    }
    i = end;
  }
  if (i !== riffEnd || width < 1 || height < 1) throw bad();
  const trailing = b.length - riffEnd;
  if (trailing > 0) {
    const why = findDangerous(b.subarray(riffEnd));
    if (why) throw threat(why);
  }
  return { width, height, trailing };
}

function inspectJpeg(b: Uint8Array): { width: number; height: number; trailing: number } {
  let i = 2;
  let width = 0, height = 0, sawScan = false, eoi = -1, segments = 0;
  while (i + 1 < b.length) {
    if (++segments > 4096) throw bad();
    if (b[i] !== 0xff) throw bad();
    while (i < b.length && b[i + 1] === 0xff) i++; // fill bytes
    const marker = b[i + 1];
    if (marker === 0xd9) {
      eoi = i + 2;
      break;
    }
    if (marker === 0x00 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) {
      i += 2;
      continue;
    }
    if (i + 4 > b.length) throw bad();
    const len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2 || i + 2 + len > b.length) throw bad();
    const seg = b.subarray(i + 4, i + 2 + len);
    if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker)) {
      if (seg.length < 6) throw bad();
      height = (seg[1] << 8) | seg[2];
      width = (seg[3] << 8) | seg[4];
    } else if (marker !== 0xdb && marker !== 0xc4 && marker !== 0xda && marker !== 0xdd) {
      // APPn, COM and other metadata: nothing executable or archived may hide here.
      const why = findDangerous(seg);
      if (why) throw threat(why);
    }
    i += 2 + len;
    if (marker === 0xda) {
      sawScan = true;
      // skip entropy-coded data up to the next real marker
      while (i + 1 < b.length) {
        if (b[i] === 0xff && b[i + 1] !== 0x00 && !(b[i + 1] >= 0xd0 && b[i + 1] <= 0xd7) && b[i + 1] !== 0xff) break;
        i++;
      }
    }
  }
  if (eoi < 0 || !sawScan || width < 1 || height < 1) throw bad();
  const trailing = b.length - eoi;
  if (trailing > 0) {
    const why = findDangerous(b.subarray(eoi));
    if (why) throw threat(why);
  }
  return { width, height, trailing };
}

/**
 * Checks an untrusted upload. [ext] is the extension of the storage path and [mime] the type the storage layer
 * recorded; both are only ever compared with the content, never believed. Throws [UploadRejected] with a plain code.
 */
export function inspectUpload(bytes: Uint8Array, opts: { ext: string; mime?: string; cfg: GuardConfig }): Inspected {
  const { cfg } = opts;
  if (bytes.length === 0) throw bad();
  if (bytes.length > cfg.maxBytes) {
    throw new UploadRejected("too_large", `File is larger than ${Math.round(cfg.maxBytes / 1048576)} MB.`);
  }
  const kind = sniffKind(bytes);
  if (!kind) {
    const head = bytes.subarray(0, 2048);
    if (has(head, 0, enc("%PDF-")) || has(head, 0, enc("GIF8"))) {
      throw new UploadRejected("unsupported_format", SUPPORTED);
    }
    const why = findDangerous(head);
    if (why) throw threat(why);
    throw new UploadRejected("unsupported_format", SUPPORTED);
  }
  const ext = opts.ext.toLowerCase().replace(/^\./, "");
  const extKind = ext === "jpg" || ext === "jpeg" ? "jpeg" : ext === "png" ? "png" : ext === "webp" ? "webp" : null;
  if (extKind !== kind) throw bad("The file type does not match its content.");
  const mime = (opts.mime ?? "").toLowerCase().split(";")[0].trim();
  if (mime && mime !== "application/octet-stream" && mime !== `image/${kind}` && !(kind === "jpeg" && mime === "image/jpg")) {
    throw bad("The file type does not match its content.");
  }

  let r: { width: number; height: number; trailing: number };
  if (kind === "png") r = inspectPng(bytes);
  else if (kind === "jpeg") r = inspectJpeg(bytes);
  else r = inspectWebp(bytes);
  if (r.width > cfg.maxSide || r.height > cfg.maxSide || r.width * r.height > cfg.maxPixels) {
    throw new UploadRejected("too_large", "The picture has too many pixels.");
  }
  return { kind, ...r };
}
