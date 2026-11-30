// POST { path, kind: "photo" | "primary" | "gallery" | "selfie", replaces?, request_id?, slot?, pose_ok? }
//   kind "selfie" with slot "front" | "left" | "right": the guided three-photo check (pose_ok = the phone's face check)
//   kind "photo": one of the 6 profile slots; `replaces` swaps a slot in place
//   and the old encrypted object is deleted from storage immediately.
// Secure upload pipeline: quarantine -> validate (JPEG/PNG only, size, header limits, polyglots) -> malware scan ->
// decode/re-encode (strips EXIF/GPS, writes a new file) -> moderate -> encrypt (AES-256-GCM envelope) -> publish.
// Fails closed: a photo that could not be scanned is kept hidden until it has been. Every attempt is audited.
// Answers carry only a short code and a safe message, never scanner or provider detail.
import { admin, rateLimit, requireUser, securityEvent } from "../_shared/auth.ts";
import { handle, HttpError, json } from "../_shared/http.ts";
import { RejectedImage, sanitizeImage } from "../_shared/image.ts";
import { sealMedia } from "../_shared/media_crypto.ts";
import { betaAutoApproveActive, moderate } from "../_shared/moderation.ts";
import { scanUpload } from "../_shared/malware.ts";
import { guardConfig, inspectUpload, UploadRejected } from "../_shared/upload_guard.ts";

const PATH = /^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(jpg|png|webp)$/;
const MESSAGES: Record<string, string> = {
  unsupported_format: "Unsupported image format. Only JPG and PNG images are supported.",
  too_large: "Image exceeds the maximum file size.",
  invalid_image: "Invalid or corrupted image.",
  security_threat: "Potential security threat detected.",
  explicit_content:
    "Your profile picture contains content that does not meet our community guidelines. Please upload an appropriate JPG or PNG image.",
};
const env = (k: string) => Deno.env.get(k);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

Deno.serve((req) =>
  handle(req, async () => {
    if (req.method !== "POST") throw new HttpError(405, "method", "POST only.");
    const { user } = await requireUser(req);
    await rateLimit(user.id, "process_image", 20, 3600);
    await rateLimit(user.id, "process_image_day", 60, 86400);

    const body = await req.json().catch(() => ({}));
    const path = String(body.path ?? "");
    const kind = ["photo", "primary", "gallery", "selfie"].includes(body.kind) ? (body.kind as string) : null;
    const requestId = String(body.request_id ?? "");
    const replaces = body.replaces == null ? null : String(body.replaces);
    const slot = ["front", "left", "right"].includes(String(body.slot)) ? String(body.slot) : null;
    const poseOk = body.pose_ok === true;
    if (
      !kind || !PATH.test(path) || !path.startsWith(`${user.id}/`) || (kind === "selfie" && !UUID.test(requestId)) ||
      (replaces !== null && (kind !== "photo" || !UUID.test(replaces))) || (body.slot != null && (kind !== "selfie" || !slot))
    ) {
      await securityEvent(user.id, "upload_path_rejected", "warning", {});
      throw new HttpError(400, "bad_request", "Invalid upload.");
    }

    const { data: blob, error: dlErr } = await admin.storage.from("uploads_quarantine").download(path);
    // The quarantine copy is removed whatever happens next.
    await admin.storage.from("uploads_quarantine").remove([path]);
    if (dlErr || !blob) throw new HttpError(404, "not_found", "Upload not found.");

    // Cooldown after repeated refusals (a malware hit counts as eight). The table may not exist yet: then no cooldown.
    const { data: blocks } = await admin.rpc("service_recent_upload_blocks", { p_user: user.id, p_minutes: 60 });
    if (typeof blocks === "number" && blocks >= 8) {
      throw new HttpError(429, "rate_limited", "Too many photo attempts. Please try again in an hour.");
    }

    const raw = new Uint8Array(await blob.arrayBuffer());
    const sha = await sha256Hex(raw);
    const refuse = async (code: string, outcome: "rejected" | "malware", labels: Record<string, unknown> = {}, scan?: string) => {
      await audit(user.id, kind, outcome, code, scan, labels, raw.length, null, null, sha);
      await securityEvent(
        user.id,
        outcome === "malware" ? "upload_malware_detected" : "upload_rejected",
        outcome === "malware" ? "critical" : "info",
        { code, kind },
      );
      throw new HttpError(422, code, MESSAGES[code] ?? MESSAGES.invalid_image);
    };

    // 1. Format, size, header limits, container walk, polyglots. Nothing is decoded yet.
    try {
      inspectUpload(raw, { ext: path.split(".").pop() ?? "", mime: blob.type, cfg: guardConfig(env) });
    } catch (e) {
      if (e instanceof UploadRejected) await refuse(e.code, e.code === "security_threat" ? "malware" : "rejected");
      throw e;
    }
    // 2. Malware scan of the original bytes. "unavailable" is never treated as clean (see the hold below).
    const scan = await scanUpload(raw, env);
    if (scan.status === "infected") await refuse("security_threat", "malware", {}, "infected");

    // 3. Decode and re-encode into a brand-new file.
    let clean;
    try {
      clean = await sanitizeImage(raw);
    } catch (e) {
      if (e instanceof RejectedImage) await refuse("invalid_image", "rejected", {}, scan.status);
      throw e;
    }

    let verdict = await moderate(clean.webp);
    // With no moderation provider configured, the time-limited closed-beta window
    // (MODERATION_AUTO_APPROVE_UNTIL) publishes everyone's photos alike: no account,
    // staff included, is treated differently. It never overrides a provider's
    // answer or error, and verification selfies always go to review.
    if (
      verdict.status === "pending" && verdict.labels.provider === "none" && kind !== "selfie" &&
      betaAutoApproveActive((k) => Deno.env.get(k))
    ) {
      verdict = { status: "approved", labels: { provider: "beta_auto_approve" } };
    }
    // Dashboard setting for profile photos: automatic (default) approves a photo the safety scan has no objection to,
    // also when no scan provider is configured; manual sends every photo to the review queue. A flagged photo always
    // waits for review and a rejected one is never published. Selfies are handled by their own setting below.
    if (kind !== "selfie" && verdict.status !== "rejected") {
      const { data: auto, error: autoErr } = await admin.rpc("profile_photos_auto_approve");
      const automatic = autoErr ? true : auto !== false;
      if (!automatic && verdict.status === "approved") {
        verdict = { status: "pending", labels: { ...verdict.labels, review: "manual_setting" } };
      } else if (automatic && verdict.status === "pending" && verdict.labels.provider === "none") {
        verdict = { status: "approved", labels: { provider: "auto_approve_setting" } };
      }
    }
    if (verdict.status === "rejected") {
      await securityEvent(user.id, "upload_blocked_by_moderation", "warning", {});
      await refuse("explicit_content", "rejected", verdict.labels, scan.status);
    }
    // Fail closed: without a clean scan the photo is stored encrypted but stays hidden; the maintenance job releases it
    // (or rejects it) once the scanner has looked at it. `intended` remembers what the safety check decided.
    const held = scan.status !== "clean";
    if (held) verdict = { status: "pending", labels: { ...verdict.labels, intended: verdict.status } };
    verdict.labels.scan = scan.status;

    const mediaId = crypto.randomUUID();
    const sealed = await sealMedia(mediaId, clean.webp);
    const storagePath = `${user.id}/${mediaId}.bin`;
    const { error: upErr } = await admin.storage.from("media_encrypted")
      .upload(storagePath, sealed.ciphertext, { contentType: "application/octet-stream", upsert: false });
    if (upErr) throw upErr;

    const { error: insErr } = await admin.from("media_objects").insert({
      id: mediaId,
      owner_id: user.id,
      kind,
      status: verdict.status,
      storage_path: storagePath,
      wrapped_dek: sealed.wrappedDek,
      kek_id: sealed.kekId,
      nonce: sealed.nonce,
      sha256: sealed.sha256,
      width: clean.width,
      height: clean.height,
      bytes: clean.webp.length,
      moderation: verdict.labels,
      reviewed_at: verdict.status === "approved" ? new Date().toISOString() : null,
      replaces,
    });
    if (insErr) {
      await admin.storage.from("media_encrypted").remove([storagePath]);
      throw insErr;
    }
    await audit(
      user.id,
      kind,
      held ? "held" : verdict.status === "approved" ? "approved" : "pending",
      held ? "scan_unavailable" : verdict.status === "pending" ? "manual_review" : null,
      scan.status,
      verdict.labels,
      raw.length,
      clean.width,
      clean.height,
      sha,
    );

    if (kind === "selfie") {
      // Verification selfies are never published: linked to the pending
      // request for staff review and purged 30 days after review.
      if (slot) {
        // Guided check: the third photo completes the request and may approve it on the spot.
        const { data: decision, error } = await admin.rpc("attach_verification_photo", {
          p_user: user.id,
          p_request: requestId,
          p_media: mediaId,
          p_slot: slot,
          p_pose_ok: poseOk && !held, // an unscanned selfie is never approved automatically
        });
        if (error) {
          await admin.from("media_objects").update({ status: "deleted" }).eq("id", mediaId);
          throw new HttpError(409, "expired", "That verification expired. Start again.");
        }
        return json(req, { media_id: mediaId, status: decision === "approved" ? "approved" : "pending" });
      }
      const { error } = await admin.rpc("attach_verification_selfie", {
        p_user: user.id,
        p_request: requestId,
        p_media: mediaId,
      });
      if (error) {
        await admin.from("media_objects").update({ status: "deleted" }).eq("id", mediaId);
        throw new HttpError(409, "expired", "That verification expired. Start again.");
      }
      return json(req, { media_id: mediaId, status: "pending" });
    }

    if (kind === "photo" && replaces) {
      // Only the owner's own published photo can be replaced.
      const { data: old } = await admin.from("media_objects").select("owner_id, status").eq("id", replaces).maybeSingle();
      if (!old || old.owner_id !== user.id || old.status === "deleted") {
        await discard(mediaId, storagePath);
        throw new HttpError(404, "not_found", "That photo is no longer on your profile.");
      }
    }

    if (verdict.status === "approved") {
      const { data: dead, error } = await admin.rpc("attach_media", { p_media: mediaId });
      if (error) {
        await discard(mediaId, storagePath);
        if (error.hint === "PHOTO_SLOTS_FULL") throw new HttpError(409, "slots_full", "All 6 photo slots are full.");
        throw error;
      }
      // Storage hygiene: a replaced photo's object is deleted right away.
      const paths = (dead as string[] | null) ?? [];
      if (paths.length) await admin.storage.from("media_encrypted").remove(paths);
    }
    return json(req, { media_id: mediaId, status: verdict.status, review: verdict.status === "pending" ? "manual" : undefined });
  })
);

async function sha256Hex(b: Uint8Array): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", b as Uint8Array<ArrayBuffer>));
  return Array.from(d, (x) => x.toString(16).padStart(2, "0")).join("");
}

/** Upload audit trail (staff-only table). A logging failure never blocks or leaks into the upload. */
async function audit(
  userId: string,
  kind: string,
  outcome: string,
  reason: string | null,
  scan: string | undefined,
  labels: Record<string, unknown>,
  bytes: number,
  width: number | null,
  height: number | null,
  sha: string,
) {
  await admin.rpc("service_log_upload", {
    p_user: userId,
    p_kind: kind,
    p_outcome: outcome,
    p_reason: reason,
    p_scan: scan ?? null,
    p_labels: labels,
    p_bytes: bytes,
    p_width: width,
    p_height: height,
    p_sha: sha,
  });
}

async function discard(mediaId: string, storagePath: string) {
  await admin.from("media_objects").update({ status: "deleted" }).eq("id", mediaId);
  await admin.storage.from("media_encrypted").remove([storagePath]);
}
