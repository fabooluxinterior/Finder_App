-- migration-id: 20261221000000_photo_minimum
-- description: Four photos are mandatory. Onboarding already needs four, but removing a photo later had no minimum, so a
--   person could drop below four and silently leave Discover. remove_photo (same signature) now refuses, for an onboarded
--   person, a removal that would leave fewer than four live photos, with a plain message and hint PHOTO_MINIMUM. Replacing a
--   photo is unaffected, a person still in onboarding can remove freely, and a dead or rejected entry can always be removed.
--   Nothing is deleted or rewritten by this migration.
-- tables: none
-- columns-added: none
-- backward-compat: Additive. Older apps get a refusal message from the server instead of removing; no existing data changes.
-- recovery: re-apply remove_photo from 20261111000000_profile_builder.sql.
-- user-data: none changed.
-- =============================================================================

create or replace function public.remove_photo(p_media uuid)
returns text language plpgsql security definer set search_path = public as $$
declare v_path text; v_onboarded boolean; v_live int; v_target_live boolean;
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;

  select coalesce(p.is_onboarded, false) into v_onboarded from public.profiles p where p.id = auth.uid();
  select exists (select 1 from public.media_objects m
                  where m.id = p_media and m.owner_id = auth.uid() and m.kind = 'photo' and m.status = 'approved'
                    and p_media::text = any (coalesce((select photo_urls from public.profiles where id = auth.uid()), '{}')))
    into v_target_live;
  if coalesce(v_onboarded, false) and v_target_live then
    select count(*) into v_live
      from unnest(coalesce((select photo_urls from public.profiles where id = auth.uid()), '{}')) x
     where exists (select 1 from public.media_objects m where m.id::text = x and m.status = 'approved');
    if v_live - 1 < 4 then
      raise exception 'Profiles need 4 photos. Replace this photo instead of removing it.'
        using errcode = 'P0001', hint = 'PHOTO_MINIMUM';
    end if;
  end if;

  update public.media_objects set status = 'deleted'
   where id = p_media and owner_id = auth.uid() and kind in ('photo', 'primary', 'gallery') and status <> 'deleted'
  returning storage_path into v_path;
  if v_path is null then raise exception 'Photo not found' using errcode = 'P0002'; end if;
  update public.profiles set photo_urls = array_remove(photo_urls, p_media::text) where id = auth.uid();
  return v_path;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261221000000_photo_minimum', 'remove_photo refuses to go below four live photos for an onboarded person', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
