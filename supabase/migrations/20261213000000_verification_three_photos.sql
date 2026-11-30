-- migration-id: 20261213000000_verification_three_photos
-- description: Guided selfie verification with three live photos (front, head turned left, head turned right) and the
--   dashboard's photo review settings. Selfies are reviewed by staff by default; an admin can switch on automatic
--   approval (when all three photos arrive and the phone's own face check passed, the badge is given at once, except
--   for a spot-check share that still goes to staff). Profile photos are approved automatically by default (the
--   safety scan decides; flagged ones go to staff) and an admin can switch that to manual. The old single-selfie
--   path keeps working for older app versions. Nothing is deleted or rewritten.
-- tables: public.verification_requests (columns added); public.verification_settings (new)
-- columns-added: verification_requests.media_left_id, media_right_id, decision, pose_ok
-- backward-compat: Additive. attach_verification_selfie and mod_verification_queue are unchanged.
-- recovery: drop function public.attach_verification_photo(uuid, uuid, uuid, text, boolean);
--   drop function public.mod_verification_queue_v2(); drop function public.verification_settings_get();
--   drop function public.admin_set_verification_settings(boolean, int, boolean); drop function public.profile_photos_auto_approve();
--   drop table public.verification_settings;
--   alter table public.verification_requests drop column media_left_id, drop column media_right_id,
--   drop column decision, drop column pose_ok;
-- user-data: none changed. Existing requests keep their status and photo.
-- =============================================================================

alter table public.verification_requests
  add column if not exists media_left_id  uuid references public.media_objects (id) on delete set null,
  add column if not exists media_right_id uuid references public.media_objects (id) on delete set null,
  add column if not exists decision text check (decision in ('auto', 'manual')),
  add column if not exists pose_ok boolean;

create table if not exists public.verification_settings (
  id                 boolean primary key default true check (id),
  auto_approve       boolean not null default false,  -- selfies: manual review by default
  spot_check_percent int not null default 25 check (spot_check_percent between 0 and 100),
  profile_photos_auto boolean not null default true,  -- profile photos: automatic approval by default
  updated_at         timestamptz not null default now()
);
insert into public.verification_settings (id) values (true) on conflict do nothing;
alter table public.verification_settings enable row level security;
revoke all on public.verification_settings from anon, authenticated;

-- Called by process-image (service role) for each of the three photos. Returns 'waiting' until the third arrives, then
-- 'approved' (automatic) or 'manual' (sent to staff).
create or replace function public.attach_verification_photo(p_user uuid, p_request uuid, p_media uuid, p_slot text, p_pose_ok boolean)
returns text language plpgsql security definer set search_path = public as $$
declare v public.verification_requests; s public.verification_settings; v_auto boolean;
begin
  if p_slot not in ('front', 'left', 'right') then raise exception 'Bad slot' using errcode = '22023'; end if;
  update public.verification_requests
     set media_id       = case when p_slot = 'front' then p_media else media_id end,
         media_left_id  = case when p_slot = 'left'  then p_media else media_left_id end,
         media_right_id = case when p_slot = 'right' then p_media else media_right_id end,
         pose_ok        = coalesce(pose_ok, true) and coalesce(p_pose_ok, false)
   where id = p_request and user_id = p_user and status = 'awaiting_photo' and created_at > now() - interval '15 minutes'
   returning * into v;
  if not found then raise exception 'Verification request expired. Start again.' using errcode = 'P0002'; end if;
  if v.media_id is null or v.media_left_id is null or v.media_right_id is null then return 'waiting'; end if;

  select * into s from public.verification_settings where id = true;
  v_auto := coalesce(s.auto_approve, false) and coalesce(v.pose_ok, false) and (random() * 100 >= coalesce(s.spot_check_percent, 100));
  if v_auto then
    update public.verification_requests
       set status = 'approved', decision = 'auto', submitted_at = now(), reviewed_at = now()
     where id = p_request;
    update public.profiles set is_verified = true where id = p_user;
    insert into public.access_audit_log (actor_id, action, target_type, target_id, reason)
    values (p_user, 'auto_approve_verification', 'verification', p_request::text, 'three photos, pose check passed');
    return 'approved';
  end if;
  update public.verification_requests set status = 'pending', decision = 'manual', submitted_at = now() where id = p_request;
  return 'manual';
end $$;
revoke all on function public.attach_verification_photo(uuid, uuid, uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.attach_verification_photo(uuid, uuid, uuid, text, boolean) to service_role;

-- Staff queue with all three photos.
create or replace function public.mod_verification_queue_v2()
returns table (request_id uuid, user_id uuid, full_name text, pose text, selfie_media uuid, left_media uuid, right_media uuid,
               profile_media text, submitted_at timestamptz, pose_ok boolean)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then
    perform public.log_security_event('staff_access_denied', 'critical', '{"area":"verification_queue"}');
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  return query
    select v.id, v.user_id, p.full_name, v.pose, v.media_id, v.media_left_id, v.media_right_id, p.avatar_urls[1], v.submitted_at, v.pose_ok
      from public.verification_requests v join public.profiles p on p.id = v.user_id
     where v.status = 'pending' and v.media_id is not null
     order by v.submitted_at limit 100;
end $$;

create or replace function public.verification_settings_get()
returns table (auto_approve boolean, spot_check_percent int, profile_photos_auto boolean) language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query select s.auto_approve, s.spot_check_percent, s.profile_photos_auto from public.verification_settings s where s.id = true;
end $$;

-- Selfie automatic approval, the spot-check share, and automatic approval of profile photos.
create or replace function public.admin_set_verification_settings(p_auto boolean, p_percent int, p_profile_auto boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_percent is null or p_percent < 0 or p_percent > 100 then raise exception 'Percent must be 0 to 100' using errcode = '22023'; end if;
  update public.verification_settings
     set auto_approve = coalesce(p_auto, false), spot_check_percent = p_percent,
         profile_photos_auto = coalesce(p_profile_auto, true), updated_at = now()
   where id = true;
  insert into public.access_audit_log (actor_id, action, target_type, target_id, reason)
  values (auth.uid(), 'verification_settings', 'verification_settings', 'settings',
          'selfie_auto=' || coalesce(p_auto, false)::text || ' spot=' || p_percent::text || ' profile_auto=' || coalesce(p_profile_auto, true)::text);
end $$;

-- Read by the upload function (service role) to decide whether a profile photo is approved automatically.
create or replace function public.profile_photos_auto_approve()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select profile_photos_auto from public.verification_settings where id = true), true);
$$;
revoke all on function public.profile_photos_auto_approve() from public, anon, authenticated;
grant execute on function public.profile_photos_auto_approve() to service_role;

revoke all on function public.mod_verification_queue_v2(), public.verification_settings_get(), public.admin_set_verification_settings(boolean, int, boolean) from public, anon;
grant execute on function public.mod_verification_queue_v2(), public.verification_settings_get(), public.admin_set_verification_settings(boolean, int, boolean) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261213000000_verification_three_photos', 'Three-photo selfie verification with automatic approval and staff spot checks',
        array['public.verification_requests', 'public.verification_settings'],
        array['verification_requests.media_left_id', 'verification_requests.media_right_id', 'verification_requests.decision', 'verification_requests.pose_ok'])
on conflict (migration_id) do nothing;
