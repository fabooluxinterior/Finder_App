-- migration-id: 20261218000000_auto_photo_approval
-- description: Profile photos are approved automatically. Photos wait in "pending" only when no AI safety check is
--   configured (moderation provider "none") or when staff must look at them; until now a person had to tick each one in
--   the dashboard. A small job now approves, every 15 seconds, the pending PHOTOS whose automatic check had no objection
--   (provider "none": nothing flagged them). It never touches selfies, never touches a photo a safety check flagged or
--   rejected, never approves for a suspended or banned person, and leaves a photo pending when it cannot be attached
--   (for example the owner already has 6 photos). One switch (default ON) turns it off again; the dashboard shows it.
--   Each automatic approval is written to security_events. Nothing is deleted.
-- tables: public.photo_review_settings (new, one row)
-- columns-added: none
-- backward-compat: Additive. Older apps and dashboards keep working; staff can still approve or reject by hand.
-- recovery: select cron.unschedule(jobid) from cron.job where jobname = 'vouby-auto-photos';
--   drop function public.service_auto_approve_photos(), public.photo_auto_approve_enabled(),
--   public.admin_set_photo_auto_approve(boolean), public.admin_get_photo_auto_approve(); drop table public.photo_review_settings;
-- user-data: pending profile photos that no safety check objected to become approved (as the owner asked); no other change.
-- =============================================================================

create table if not exists public.photo_review_settings (
  id           boolean primary key default true check (id),
  auto_approve boolean not null default true,
  updated_at   timestamptz not null default now()
);
insert into public.photo_review_settings (id) values (true) on conflict do nothing;
alter table public.photo_review_settings enable row level security;
revoke all on public.photo_review_settings from public, anon, authenticated;

create or replace function public.photo_auto_approve_enabled()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select auto_approve from public.photo_review_settings where id = true), false);
$$;

create or replace function public.admin_get_photo_auto_approve()
returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return public.photo_auto_approve_enabled();
end $$;

create or replace function public.admin_set_photo_auto_approve(p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Choose on or off' using errcode = '22023'; end if;
  update public.photo_review_settings set auto_approve = p_on, updated_at = now() where id = true;
  insert into public.access_audit_log (actor_id, action, target_type, target_id, reason)
  values (auth.uid(), 'photo_auto_approve', 'settings', case when p_on then 'on' else 'off' end, null);
end $$;

-- The job body. Returns how many photos it approved.
create or replace function public.service_auto_approve_photos()
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_n int := 0; v_count int;
begin
  if not public.photo_auto_approve_enabled() then return 0; end if;
  for r in
    select m.id, m.owner_id, m.replaces from public.media_objects m
     where m.status = 'pending' and m.kind = 'photo'
       and coalesce(m.moderation->>'provider', '') = 'none'
       and m.created_at < now() - interval '3 seconds'
     order by m.created_at limit 50
  loop
    begin
      if public.is_moderation_hidden(r.owner_id) then continue; end if;
      if r.replaces is null then
        select coalesce(cardinality(photo_urls), 0) into v_count from public.profiles where id = r.owner_id;
        if v_count >= 6 then continue; end if;
      end if;
      update public.media_objects set status = 'approved', reviewed_at = now() where id = r.id and status = 'pending';
      perform public.attach_media(r.id);
      insert into public.security_events (user_id, kind, severity, details)
      values (r.owner_id, 'photo_auto_approved', 'info', jsonb_build_object('media', r.id));
      v_n := v_n + 1;
    exception when others then
      -- this photo could not be attached: the sub-transaction rolls back and it stays pending for a person
      raise notice 'auto approve skipped %: %', r.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

revoke all on function public.photo_auto_approve_enabled(), public.service_auto_approve_photos() from public, anon, authenticated;
grant execute on function public.photo_auto_approve_enabled(), public.service_auto_approve_photos() to service_role;
revoke all on function public.admin_get_photo_auto_approve(), public.admin_set_photo_auto_approve(boolean) from public, anon;
grant execute on function public.admin_get_photo_auto_approve(), public.admin_set_photo_auto_approve(boolean) to authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'vouby-auto-photos';
  perform cron.schedule('vouby-auto-photos', '15 seconds', 'select public.service_auto_approve_photos()');
exception when others then
  raise notice 'pg_cron not available, auto photo approval job not created: %', sqlerrm;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261218000000_auto_photo_approval', 'Automatic approval of pending profile photos nothing flagged (switchable)', array['public.photo_review_settings'], array[]::text[])
on conflict (migration_id) do nothing;
