-- migration-id: 20261214000000_upload_security
-- description: Secure photo upload. Adds a private audit log of every upload attempt (approved, held, rejected,
--   malware), staff-only history and statistics, a rule that staff cannot approve a photo that has not passed the
--   malware scan, a service function that releases held photos once the scanner has cleared them, and tightens the
--   quarantine bucket to 5 MB and JPEG/PNG. Nothing is deleted or rewritten.
-- tables: public.upload_audit_log (new); public.media_objects (unchanged, moderation json gains a scan field)
-- columns-added: none
-- backward-compat: Additive. Photos uploaded before this change have no scan field and stay approvable. mod_review_media
--   keeps its signature and only refuses photos whose scan is unavailable or infected.
-- recovery: Additive. drop function public.mod_upload_audit(text, int), public.mod_upload_stats(),
--   public.service_log_upload(uuid, text, text, text, text, jsonb, int, int, int, text), public.service_recent_upload_blocks(uuid, int),
--   public.service_held_media(int), public.service_release_held(uuid, boolean); drop table public.upload_audit_log;
--   restore mod_review_media from 20261108000000_security.sql; set the quarantine bucket limits back to 8 MB and webp allowed.
-- user-data: none

create table if not exists public.upload_audit_log (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  kind       text not null,
  outcome    text not null check (outcome in ('approved', 'pending', 'held', 'rejected', 'malware')),
  reason     text,
  scan       text,
  labels     jsonb not null default '{}',
  bytes      int,
  width      int,
  height     int,
  sha256     text,
  created_at timestamptz not null default now()
);
create index if not exists upload_audit_user_idx on public.upload_audit_log (user_id, created_at desc);
create index if not exists upload_audit_outcome_idx on public.upload_audit_log (outcome, created_at desc);
alter table public.upload_audit_log enable row level security;
revoke all on public.upload_audit_log from public, anon, authenticated;

-- Written by process-image (service role) for every attempt.
create or replace function public.service_log_upload(p_user uuid, p_kind text, p_outcome text, p_reason text, p_scan text,
                                                     p_labels jsonb, p_bytes int, p_width int, p_height int, p_sha text)
returns void language sql security definer set search_path = public as $$
  insert into public.upload_audit_log (user_id, kind, outcome, reason, scan, labels, bytes, width, height, sha256)
  values (p_user, left(coalesce(p_kind, ''), 20), p_outcome, left(p_reason, 80), left(p_scan, 20), coalesce(p_labels, '{}'),
          p_bytes, p_width, p_height, left(p_sha, 64));
$$;

-- How many uploads of this user were refused recently (cooldown after repeated rejections or any malware hit).
create or replace function public.service_recent_upload_blocks(p_user uuid, p_minutes int)
returns int language sql stable security definer set search_path = public as $$
  select coalesce(sum(case when outcome = 'malware' then 8 else 1 end), 0)::int
    from public.upload_audit_log
   where user_id = p_user and outcome in ('rejected', 'malware') and created_at > now() - make_interval(mins => greatest(p_minutes, 1));
$$;

-- Staff history. Moderators and admins only; every view is written to the access audit log.
create or replace function public.mod_upload_audit(p_outcome text default null, p_limit int default 100)
returns table (id bigint, user_id uuid, full_name text, kind text, outcome text, reason text, scan text, labels jsonb,
               width int, height int, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then
    perform public.log_security_event('staff_access_denied', 'critical', '{"area":"upload_audit"}');
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  insert into public.access_audit_log (actor_id, action, target_type, target_id)
  values (auth.uid(), 'view_upload_audit', 'upload_audit', coalesce(p_outcome, 'all'));
  return query
    select a.id, a.user_id, p.full_name, a.kind, a.outcome, a.reason, a.scan, a.labels, a.width, a.height, a.created_at
      from public.upload_audit_log a left join public.profiles p on p.id = a.user_id
     where p_outcome is null or a.outcome = p_outcome
     order by a.created_at desc limit least(greatest(p_limit, 1), 300);
end $$;

create or replace function public.mod_upload_stats()
returns table (outcome text, last_24h bigint, total bigint)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    select a.outcome, count(*) filter (where a.created_at > now() - interval '24 hours'), count(*)
      from public.upload_audit_log a group by a.outcome order by a.outcome;
end $$;

-- A photo that has not passed the malware scan can never be approved by a person (no bypass).
create or replace function public.mod_review_media(p_media uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_scan text;
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  select coalesce(moderation ->> 'scan', 'legacy') into v_scan from public.media_objects where id = p_media and status = 'pending';
  if not found then raise exception 'Not pending' using errcode = 'P0002'; end if;
  if p_approve and v_scan not in ('clean', 'legacy') then
    raise exception 'This photo has not passed the security scan yet.' using errcode = 'P0001';
  end if;
  update public.media_objects set status = case when p_approve then 'approved' else 'rejected' end, reviewed_at = now()
   where id = p_media and status = 'pending';
  insert into public.access_audit_log (actor_id, action, target_type, target_id)
  values (auth.uid(), case when p_approve then 'approve_media' else 'reject_media' end, 'media', p_media::text);
  if p_approve then perform public.attach_media(p_media); end if;
end $$;

-- Photos kept hidden because the scanner was not available when they arrived.
create or replace function public.service_held_media(p_limit int default 50)
returns table (id uuid, storage_path text, wrapped_dek text, kek_id text, nonce text, sha256 text)
language sql stable security definer set search_path = public as $$
  select m.id, m.storage_path, m.wrapped_dek, m.kek_id, m.nonce, m.sha256
    from public.media_objects m
   where m.status = 'pending' and m.moderation ->> 'scan' = 'unavailable'
   order by m.created_at limit least(greatest(p_limit, 1), 200);
$$;

-- After a held photo is scanned: infected -> rejected; clean -> the scan is recorded and, if the safety check had
-- approved it, it goes live now. Returns the storage paths of any photo it replaced (the caller deletes them).
create or replace function public.service_release_held(p_media uuid, p_clean boolean)
returns text[] language plpgsql security definer set search_path = public as $$
declare m public.media_objects; dead text[];
begin
  select * into m from public.media_objects where id = p_media and status = 'pending' and moderation ->> 'scan' = 'unavailable' for update;
  if not found then return '{}'; end if;
  if not p_clean then
    update public.media_objects set status = 'rejected', reviewed_at = now(),
           moderation = moderation || jsonb_build_object('scan', 'infected') where id = p_media;
    return '{}';
  end if;
  update public.media_objects set moderation = moderation || jsonb_build_object('scan', 'clean') where id = p_media;
  if m.moderation ->> 'intended' = 'approved' then
    update public.media_objects set status = 'approved', reviewed_at = now() where id = p_media;
    select public.attach_media(p_media) into dead;
  end if;
  return coalesce(dead, '{}');
end $$;

-- Retention: audit rows older than p_days are removed by the maintenance job (narrow WHERE, an expiry, not a reset).
create or replace function public.service_purge_upload_audit(p_days int)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  delete from public.upload_audit_log where created_at < now() - make_interval(days => greatest(p_days, 30));
  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.service_log_upload(uuid, text, text, text, text, jsonb, int, int, int, text),
  public.service_recent_upload_blocks(uuid, int), public.service_held_media(int), public.service_release_held(uuid, boolean), public.service_purge_upload_audit(int)
  from public, anon, authenticated;
grant execute on function public.service_log_upload(uuid, text, text, text, text, jsonb, int, int, int, text),
  public.service_recent_upload_blocks(uuid, int), public.service_held_media(int), public.service_release_held(uuid, boolean), public.service_purge_upload_audit(int)
  to service_role;
revoke all on function public.mod_upload_audit(text, int), public.mod_upload_stats() from public, anon;
grant execute on function public.mod_upload_audit(text, int), public.mod_upload_stats() to authenticated;

-- Quarantine bucket: 5 MB, JPEG and PNG only (WebP is refused at the door; see docs/IMAGE_SECURITY.md for the legacy window).
update storage.buckets set file_size_limit = 5242880, allowed_mime_types = array['image/jpeg', 'image/png']
 where id = 'uploads_quarantine';

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261214000000_upload_security', 'Upload audit log, staff history, scan-gated approval, held-photo release, 5 MB JPEG/PNG quarantine',
        array['public.upload_audit_log'], array[]::text[])
on conflict (migration_id) do nothing;
