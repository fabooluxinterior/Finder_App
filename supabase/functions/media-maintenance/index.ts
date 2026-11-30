// Service-only maintenance (call from a scheduled job with the service key):
//   POST { task: "purge" }   delete encrypted objects of removed media
//   POST { task: "rewrap" }  re-wrap data keys under MEDIA_KEK_ACTIVE (KEK rotation)
//   POST { task: "rescan" }  scan photos held while the malware scanner was unavailable, then release or reject them
//   POST { task: "quarantine_cleanup" }  remove quarantine leftovers older than 1 hour; purge old upload audit rows
//   POST { task: "daily" }   trial reminders (24 h before / at expiry) and
//                            report evidence older than 90 days after closing
import { admin } from "../_shared/auth.ts";
import { handle, HttpError, json } from "../_shared/http.ts";
import { openMedia, rewrapDek } from "../_shared/media_crypto.ts";
import { scanUpload } from "../_shared/malware.ts";

Deno.serve((req) =>
  handle(req, async () => {
    const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    if (req.headers.get("Authorization") !== `Bearer ${key}`) throw new HttpError(401, "unauthenticated", "Service only.");
    const { task } = await req.json();

    if (task === "purge") {
      const { data } = await admin.from("media_objects").select("id, storage_path").eq("status", "deleted").limit(500);
      if (data?.length) {
        await admin.storage.from("media_encrypted").remove(data.map((r) => r.storage_path));
        await admin.from("media_objects").delete().in("id", data.map((r) => r.id));
      }
      return json(req, { purged: data?.length ?? 0 });
    }

    if (task === "rewrap") {
      const active = Deno.env.get("MEDIA_KEK_ACTIVE");
      const { data } = await admin.from("media_objects").select("id, wrapped_dek, kek_id").neq("kek_id", active).limit(500);
      let n = 0;
      for (const r of data ?? []) {
        const next = await rewrapDek(r.id, r.wrapped_dek, r.kek_id);
        if (!next) continue;
        await admin.from("media_objects").update({ wrapped_dek: next.wrappedDek, kek_id: next.kekId })
          .eq("id", r.id).eq("kek_id", r.kek_id);
        n++;
      }
      return json(req, { rewrapped: n, remaining: Math.max(0, (data?.length ?? 0) - n) });
    }
    // Photos kept hidden because the scanner was down or not set up: scan them now. Clean ones go live if the safety check
    // had approved them; infected ones are rejected. Nothing is ever released without a scan.
    if (task === "rescan") {
      const { data } = await admin.rpc("service_held_media", { p_limit: 50 });
      let released = 0, rejected = 0, still = 0;
      for (
        const r of (data ?? []) as {
          id: string;
          storage_path: string;
          wrapped_dek: string;
          kek_id: string;
          nonce: string;
          sha256: string;
        }[]
      ) {
        try {
          const { data: blob } = await admin.storage.from("media_encrypted").download(r.storage_path);
          if (!blob) continue;
          const plain = await openMedia(r.id, r, new Uint8Array(await blob.arrayBuffer()));
          const res = await scanUpload(plain, (k) => Deno.env.get(k));
          if (res.status === "unavailable") {
            still++;
            continue;
          }
          const { data: dead } = await admin.rpc("service_release_held", { p_media: r.id, p_clean: res.status === "clean" });
          const paths = (dead as string[] | null) ?? [];
          if (paths.length) await admin.storage.from("media_encrypted").remove(paths);
          if (res.status === "clean") released++;
          else rejected++;
        } catch (_) {
          still++; // one bad row must not stop the rest
        }
      }
      return json(req, { released, rejected, still_held: still });
    }

    // Untrusted uploads never linger: anything left in quarantine for over an hour is removed, and upload audit rows are
    // kept for UPLOAD_AUDIT_RETENTION_DAYS (default 180).
    if (task === "quarantine_cleanup") {
      const { data: files } = await admin.storage.from("uploads_quarantine").list("", { limit: 200 });
      let removed = 0;
      for (const folder of files ?? []) {
        const { data: objs } = await admin.storage.from("uploads_quarantine").list(folder.name, { limit: 200 });
        const old = (objs ?? []).filter((o) => o.created_at && Date.now() - Date.parse(o.created_at) > 3600_000)
          .map((o) => `${folder.name}/${o.name}`);
        if (old.length) {
          await admin.storage.from("uploads_quarantine").remove(old);
          removed += old.length;
        }
      }
      const days = Math.min(Math.max(Number(Deno.env.get("UPLOAD_AUDIT_RETENTION_DAYS")) || 180, 30), 3650);
      await admin.rpc("service_purge_upload_audit", { p_days: days });
      return json(req, { quarantine_removed: removed });
    }
    if (task === "daily") {
      const { data: reminders, error } = await admin.rpc("service_trial_reminders");
      if (error) throw error;
      const { data: expired } = await admin.rpc("service_expired_evidence");
      const rows = (expired ?? []) as { id: string; storage_path: string }[];
      if (rows.length) {
        await admin.storage.from("report_evidence").remove(rows.map((r) => r.storage_path));
        await admin.rpc("service_forget_evidence", { p_ids: rows.map((r) => r.id) });
      }
      return json(req, { reminders, evidence_purged: rows.length });
    }
    throw new HttpError(400, "bad_request", "Unknown task.");
  })
);
