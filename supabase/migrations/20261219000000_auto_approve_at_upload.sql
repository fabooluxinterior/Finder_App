-- migration-id: 20261219000000_auto_approve_at_upload
-- description: New profile photos are approved at the moment they are uploaded, so the person never sees "in review".
--   The rules are the same as the 15-second job added in 20261218 (no safety check flagged it, not a selfie, owner not
--   suspended or banned, owner has room for another photo, switch on). The check now lives in one function
--   (try_auto_approve_photo) that an AFTER INSERT trigger runs for brand-new photos; replacements and anything the trigger
--   skipped are picked up by the job, which now runs every 5 seconds. Nothing is deleted; anything that cannot be approved
--   stays pending for a person, as before.
-- tables: none
-- columns-added: none
-- backward-compat: Additive. Staff can still approve or reject by hand; the switch from 20261218 turns it all off.
-- recovery: drop trigger media_auto_approve on public.media_objects; drop function public.tg_media_auto_approve(), public.try_auto_approve_photo(uuid);
--   re-run 20261218 for the previous job body and schedule.
-- user-data: none changed.
-- =============================================================================

create or replace function public.try_auto_approve_photo(p_media uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare r public.media_objects; v_count int;
begin
  if not public.photo_auto_approve_enabled() then return false; end if;
  select * into r from public.media_objects
   where id = p_media and status = 'pending' and kind = 'photo' and coalesce(moderation->>'provider', '') = 'none';
  if not found then return false; end if;
  begin
    if public.is_moderation_hidden(r.owner_id) then return false; end if;
    if r.replaces is null then
      select coalesce(cardinality(photo_urls), 0) into v_count from public.profiles where id = r.owner_id;
      if v_count >= 6 then return false; end if;
    end if;
    update public.media_objects set status = 'approved', reviewed_at = now() where id = r.id and status = 'pending';
    perform public.attach_media(r.id);
    insert into public.security_events (user_id, kind, severity, details)
    values (r.owner_id, 'photo_auto_approved', 'info', jsonb_build_object('media', r.id));
    return true;
  exception when others then
    raise notice 'auto approve skipped %: %', r.id, sqlerrm;
    return false; -- the sub-transaction rolled back: the photo stays pending for a person
  end;
end $$;

create or replace function public.service_auto_approve_photos()
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_n int := 0;
begin
  if not public.photo_auto_approve_enabled() then return 0; end if;
  for r in
    select m.id from public.media_objects m
     where m.status = 'pending' and m.kind = 'photo' and coalesce(m.moderation->>'provider', '') = 'none'
       and m.created_at < now() - interval '2 seconds'
     order by m.created_at limit 50
  loop
    if public.try_auto_approve_photo(r.id) then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;

-- Brand-new photos (not replacements) are approved right as they are stored. The edge function checks a replacement's
-- ownership after it inserts the row, so replacements are left to the job.
create or replace function public.tg_media_auto_approve()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'pending' and new.kind = 'photo' and new.replaces is null then
    perform public.try_auto_approve_photo(new.id);
  end if;
  return null;
end $$;
drop trigger if exists media_auto_approve on public.media_objects;
create trigger media_auto_approve after insert on public.media_objects
  for each row execute function public.tg_media_auto_approve();

revoke all on function public.try_auto_approve_photo(uuid), public.tg_media_auto_approve() from public, anon, authenticated;
grant execute on function public.try_auto_approve_photo(uuid) to service_role;

do $$
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'vouby-auto-photos';
  perform cron.schedule('vouby-auto-photos', '5 seconds', 'select public.service_auto_approve_photos()');
exception when others then
  raise notice 'pg_cron not available, auto photo approval job not rescheduled: %', sqlerrm;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261219000000_auto_approve_at_upload', 'Photos are approved at upload; job every 5 seconds for the rest', array['public.media_objects'], array[]::text[])
on conflict (migration_id) do nothing;
