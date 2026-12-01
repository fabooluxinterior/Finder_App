-- migration-id: 20261220000000_prune_dead_photo_refs
-- description: A profile could list photos that no longer exist (the photo was deleted or rejected but its id stayed in
--   profiles.photo_urls). The profile then said "6 photos" while showing none, and every new photo was treated as "no room".
--   This (1) adds a trigger so a photo that becomes deleted or rejected is removed from its owner's list straight away,
--   (2) makes photo approval (attach_media, the dashboard approve, the automatic approval) drop dead ids of that owner before
--   counting slots, and the review list count only photos that really exist. Existing profiles are not rewritten by this
--   migration; a profile with dead entries is cleaned the next time one of its photos is approved. Only references to
--   already-deleted or rejected photos are ever removed; no photo, upload or other user data is deleted.
-- tables: none
-- columns-added: none
-- backward-compat: Additive. attach_media, mod_review_media, try_auto_approve_photo and mod_pending_media_v2 keep their signatures.
-- recovery: drop trigger media_prune_ref on public.media_objects; drop function public.tg_media_prune_ref(), public.prune_dead_photo_refs(uuid);
--   re-apply attach_media from 20261111000000, mod_review_media / mod_pending_media_v2 from 20261217000000 and try_auto_approve_photo from 20261219000000.
-- user-data: none changed by the migration itself; later approvals remove only dead photo references (see description).
-- =============================================================================

-- Removes ids that do not point to an approved photo. Returns how many profiles were changed.
create or replace function public.prune_dead_photo_refs(p_user uuid default null)
returns int language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  update public.profiles p
     set photo_urls = coalesce((
           select array_agg(t.x order by t.ord)
             from unnest(p.photo_urls) with ordinality as t(x, ord)
            where exists (select 1 from public.media_objects m where m.id::text = t.x and m.status = 'approved')), '{}')
   where (p_user is null or p.id = p_user)
     and exists (select 1 from unnest(p.photo_urls) x
                  where not exists (select 1 from public.media_objects m where m.id::text = x and m.status = 'approved'));
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- A photo that becomes deleted or rejected leaves its owner's list at once.
create or replace function public.tg_media_prune_ref()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('deleted', 'rejected') and old.status is distinct from new.status then
    update public.profiles set photo_urls = array_remove(photo_urls, new.id::text)
     where id = new.owner_id and new.id::text = any (photo_urls);
  end if;
  return null;
end $$;
drop trigger if exists media_prune_ref on public.media_objects;
create trigger media_prune_ref after update of status on public.media_objects
  for each row execute function public.tg_media_prune_ref();

-- attach_media: same as before, but dead ids are dropped first so they never count as filled slots.
create or replace function public.attach_media(p_media uuid)
returns text[] language plpgsql security definer set search_path = public as $$
declare m public.media_objects; v_photos text[]; v_pos int; v_dead text[] := '{}';
begin
  select * into m from public.media_objects where id = p_media and status = 'approved';
  if not found then raise exception 'Media not approved' using errcode = 'P0002'; end if;

  if m.kind = 'photo' then
    perform public.prune_dead_photo_refs(m.owner_id);
    select photo_urls into v_photos from public.profiles where id = m.owner_id for update;
    v_pos := case when m.replaces is null then null else array_position(v_photos, m.replaces::text) end;
    if v_pos is not null then
      v_photos[v_pos] := m.id::text;
      with gone as (
        update public.media_objects set status = 'deleted'
         where id = m.replaces and owner_id = m.owner_id and status <> 'deleted' returning storage_path)
      select coalesce(array_agg(storage_path), '{}') into v_dead from gone;
    elsif cardinality(v_photos) >= 6 then
      raise exception 'All 6 photo slots are full' using errcode = 'P0001', hint = 'PHOTO_SLOTS_FULL';
    else
      v_photos := array_append(v_photos, m.id::text);
    end if;
    update public.profiles set photo_urls = v_photos where id = m.owner_id;
  elsif m.kind = 'primary' then
    update public.media_objects set status = 'deleted'
     where owner_id = m.owner_id and kind = 'primary' and id <> m.id and status <> 'deleted';
    update public.profiles set avatar_urls = array[m.id::text] where id = m.owner_id;
  else
    insert into public.profile_private (id) values (m.owner_id) on conflict (id) do nothing;
    update public.profile_private
       set gallery_urls = (array_append(array_remove(gallery_urls, m.id::text), m.id::text))[1:9]
     where id = m.owner_id;
  end if;
  return v_dead;
end $$;

create or replace function public.mod_review_media(p_media uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare m public.media_objects; v_count int;
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  select * into m from public.media_objects where id = p_media and status = 'pending';
  if not found then raise exception 'Not pending' using errcode = 'P0002'; end if;
  if p_approve and m.kind = 'photo' and m.replaces is null then
    perform public.prune_dead_photo_refs(m.owner_id);
    select coalesce(cardinality(photo_urls), 0) into v_count from public.profiles where id = m.owner_id;
    if v_count >= 6 then
      raise exception 'This person already has 6 photos. Reject this one, or ask them to remove one first.'
        using errcode = 'P0001', hint = 'PHOTO_SLOTS_FULL';
    end if;
  end if;
  update public.media_objects set status = case when p_approve then 'approved' else 'rejected' end, reviewed_at = now()
   where id = p_media and status = 'pending';
  insert into public.access_audit_log (actor_id, action, target_type, target_id)
  values (auth.uid(), case when p_approve then 'approve_media' else 'reject_media' end, 'media', p_media::text);
  if p_approve then perform public.attach_media(p_media); end if;
end $$;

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
      perform public.prune_dead_photo_refs(r.owner_id);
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
    return false;
  end;
end $$;

create or replace function public.mod_pending_media_v2()
returns table (id uuid, owner_id uuid, kind text, created_at timestamptz, owner_name text, owner_photos int, replaces_existing boolean)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    select m.id, m.owner_id, m.kind, m.created_at, split_part(p.full_name, ' ', 1),
           (select count(*)::int from unnest(coalesce(p.photo_urls, '{}')) x
             where exists (select 1 from public.media_objects o where o.id::text = x and o.status = 'approved')),
           m.replaces is not null
      from public.media_objects m left join public.profiles p on p.id = m.owner_id
     where m.status = 'pending' and m.kind <> 'selfie' order by m.created_at limit 100;
end $$;

revoke all on function public.prune_dead_photo_refs(uuid), public.tg_media_prune_ref() from public, anon, authenticated;
grant execute on function public.prune_dead_photo_refs(uuid) to service_role;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261220000000_prune_dead_photo_refs', 'Remove dead photo references; deleted or rejected photos leave profiles at once; counts use real photos', array['public.profiles','public.media_objects'], array[]::text[])
on conflict (migration_id) do nothing;
