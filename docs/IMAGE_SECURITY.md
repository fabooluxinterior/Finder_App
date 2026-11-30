# Profile photo upload security

Every uploaded photo is untrusted until the server has validated, scanned, moderated and re-encoded it. Only then does
it become visible. This is the deployment and operations guide.

## The pipeline (one request, `process-image`)
1. **App check**: only a real JPG or PNG (by content), at most 5 MB, is sent. The app resizes it to a JPEG inside 1080 px.
2. **Authentication and limits**: signed-in user only; 20 uploads per hour and 60 per day; a cooldown after repeated
   refusals (a malware hit counts as eight).
3. **Private quarantine**: the file lands in the private bucket `uploads_quarantine` (insert-only for its owner, 5 MB,
   JPEG/PNG only). The server copies it, deletes it at once, and the cleanup job removes any leftover after one hour.
4. **Format and structure** (`_shared/upload_guard.ts`): magic bytes decide the format; extension and storage MIME must
   agree; width, height and pixel count are read from the header before decoding (decompression bombs are refused);
   PNG chunks (with CRC) and JPEG segments are walked; data hidden after the image or inside metadata that looks like an
   executable, archive, PDF or script (a polyglot) is refused. WebP, GIF, SVG, PDF, ZIP, EXE, APK, HTML, JS, PHP and
   everything else are refused.
5. **Malware scan** (`_shared/malware.ts`): a built-in check (EICAR, executable and script markers) always runs, then
   ClamAV through the scanner service in `ops/clamav/`.
6. **Decode and re-encode**: the pixels are decoded and a brand-new WebP is written (EXIF, GPS, thumbnails, ICC, any
   trailing bytes gone; orientation applied). The stored name is a random server UUID; the original name is never used.
7. **Content moderation** (`_shared/moderation.ts`): OpenAI or Google Vision on the new image. Clearly explicit is
   rejected; uncertain, provider down or not configured goes to manual review; ordinary clothing and swimwear score low
   and pass.
8. **Encrypt and store**: AES-256-GCM, private bucket `media_encrypted`, served only through the `media` function with
   `nosniff` and a locked-down CSP.

## Fail closed
If the scanner is not configured or does not answer, the photo is stored **encrypted but hidden** (status pending,
`scan: unavailable`). It is never approved or shown. `media-maintenance` `{"task":"rescan"}` scans held photos once the
scanner works: clean ones go live if the safety check had approved them, infected ones are rejected. Staff cannot
approve a photo whose scan is not clean (the database refuses it).

## Answers the app can get
`unsupported_format`, `too_large`, `invalid_image`, `security_threat`, `explicit_content`, or a pending photo ("Image
requires manual review"). The app maps each code to its fixed sentence. Scanner and provider detail never leave the server.

## Deploy checklist
1. Apply the migration `20261214000000_upload_security.sql` (additive; follow `docs/MIGRATIONS.md`, backup first).
2. Deploy the functions: `process-image`, `media`, `media-maintenance`.
3. Host the scanner: `ops/clamav/docker-compose.yml` (about 1.5 GB RAM). Set `SCAN_TOKEN` there; set the same value as
   `CLAMAV_TOKEN` and the HTTPS address as `CLAMAV_URL` in Supabase function secrets (secure form, never in Git).
4. Schedule `media-maintenance` (service key): `rescan` every 10 minutes, `quarantine_cleanup` hourly.
5. Moderation: set `OPENAI_API_KEY` or `GOOGLE_VISION_API_KEY`. Optional bars: `MODERATION_REJECT_SEXUAL` (0.8),
   `MODERATION_REVIEW_SEXUAL` (0.3).
6. Optional: `UPLOAD_MAX_BYTES` (5 MB), `UPLOAD_MAX_SIDE` (12000), `UPLOAD_MAX_PIXELS` (25000000),
   `UPLOAD_AUDIT_RETENTION_DAYS` (180).
7. Older installed app versions send WebP and will be refused until updated. To allow them briefly set
   `LEGACY_WEBP_UNTIL=YYYY-MM-DD` **and** add `image/webp` to the `uploads_quarantine` bucket's allowed types; remove both
   afterwards.

## Retention
Quarantine files: deleted immediately and swept after one hour. Rejected uploads store nothing but an audit row (user,
time, reason, scores, scan result, size, hash of the upload). Audit rows are kept 180 days by default. Stored photos are
encrypted and removed when the owner deletes them or their account.

## Staging test plan
Use a staging project only. With `ops/clamav` running:
valid JPG and PNG (approved); EXE, HTML, PHP renamed to .jpg/.png; SVG, GIF, WebP, PDF, ZIP; oversized file; truncated
file; a JPEG with a ZIP appended; a PNG with a script in a text chunk; a tiny file claiming 30000x30000 pixels; the
**EICAR** string (the built-in layer catches it even without ClamAV; with ClamAV it is caught twice); explicit and
everyday photos (use the provider's approved test content); 21 uploads in an hour (429); a request with no token (401);
a direct read of `uploads_quarantine` as another user or anonymous (denied). Automated coverage: Deno tests in
`supabase/functions/_shared/tests/upload_guard_test.ts`, SQL suite `114_upload_security_test.sql`, `ops/clamav/test_scan_server.py`,
and the Flutter `test/upload_rules_test.dart`. Real ClamAV and real nudity detection can only be exercised in staging.

## What this does not claim
Moderation is a risk filter, not a guarantee: uncertain images go to people. The malware scan is defence in depth on top
of re-encoding, which already removes anything that is not pixels. Staff never bypass the scan or the integrity checks.
