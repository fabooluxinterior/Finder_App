-- migration-id: 20261217000000_photo_review_errors
-- description: Dashboard photo review could not approve a photo whose owner already has 6 photos: the approval rolled
--   back inside attach_media ("All 6 photo slots are full") and the dashboard showed nothing. mod_review_media now says
--   so up front with a plain message and leaves the photo pending (the moderator rejects it). A new list function also
--   returns the owner's first name and how many photos they already have, so the reviewer sees it before clicking.
--   Nothing is deleted or rewritten; the old list function is kept for older dashboards.
-- tables: none
-- columns-added: none
-- backward-compat: Additive. mod_review_media keeps its signature and its behaviour for every other case.
-- recovery: re-apply the mod_review_media definition from 20261108000000_security.sql; drop function public.mod_pending_media_v2();
-- user-data: none changed.
-- =============================================================================

create or replace function public.mod_review_media(p_media uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare m public.media_objects; v_count int;
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  select * into m from public.media_objects where id = p_media and status = 'pending';
  if not found then raise exception 'Not pending' using errcode = 'P0002'; end if;
  if p_approve and m.kind = 'photo' and m.replaces is null then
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

create or replace function public.mod_pending_media_v2()
returns table (id uuid, owner_id uuid, kind text, created_at timestamptz, owner_name text, owner_photos int, replaces_existing boolean)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    select m.id, m.owner_id, m.kind, m.created_at, split_part(p.full_name, ' ', 1),
           coalesce(cardinality(p.photo_urls), 0), m.replaces is not null
      from public.media_objects m left join public.profiles p on p.id = m.owner_id
     where m.status = 'pending' and m.kind <> 'selfie' order by m.created_at limit 100;
end $$;

revoke all on function public.mod_pending_media_v2() from public, anon;
grant execute on function public.mod_pending_media_v2() to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261217000000_photo_review_errors', 'Photo review: clear error when the owner already has 6 photos; list shows owner and photo count', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
