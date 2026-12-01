-- migration-id: 20261222000000_completion_live_photos
-- description: The profile completion percentage counted every id listed in photo_urls, including ids of photos that no
--   longer exist, so a profile could earn the full 30 photo points for pictures nobody could see. It now counts only photos
--   that really exist (approved), and the formula is clamped so no part can exceed its share and the total never passes 100.
--   Same function signatures; nothing is rewritten here: a stored score is recalculated by the existing trigger the next
--   time that profile is saved.
-- tables: none
-- columns-added: none
-- backward-compat: Additive. profile_completion keeps its signature; tg_profiles_builder keeps its trigger.
-- recovery: re-apply profile_completion and tg_profiles_builder from 20261111000000_profile_builder.sql.
-- user-data: none changed.
-- =============================================================================

create or replace function public.profile_completion(
  p_photos int, p_occupation text, p_education text, p_lifestyle jsonb, p_languages int,
  p_tags int, p_bio text, p_prompts int, p_music boolean)
returns int language sql immutable as $$
  select least(100, greatest(0, round(
      least(greatest(coalesce(p_photos, 0), 0), 4) * 7.5
    + case when coalesce(btrim(p_occupation), '') <> '' then 5 else 0 end
    + case when coalesce(btrim(p_education), '') <> '' then 5 else 0 end
    + least(20.0, 20.0 * ((select count(*) from jsonb_object_keys(coalesce(p_lifestyle, '{}')))
              + case when coalesce(p_languages, 0) > 0 then 1 else 0 end) / 7)
    + least(greatest(coalesce(p_tags, 0), 0), 5) * 3
    + case when char_length(btrim(coalesce(p_bio, ''))) >= 20 then 10 else 0 end
    + least(greatest(coalesce(p_prompts, 0), 0), 2) * 5
    + case when p_music then 5 else 0 end
  )))::int;
$$;

create or replace function public.tg_profiles_builder() returns trigger language plpgsql security definer set search_path = public as $$
declare v_live int;
begin
  if tg_op = 'INSERT' or new.prompts is distinct from old.prompts then
    new.prompts := public.normalize_prompts(new.prompts);
  end if;
  -- The ordered photo list drives the legacy primary/gallery columns that
  -- media access and older RPCs read.
  if (tg_op = 'INSERT' and cardinality(new.photo_urls) > 0)
     or (tg_op = 'UPDATE' and new.photo_urls is distinct from old.photo_urls) then
    new.avatar_urls := new.photo_urls[1:1];
  end if;
  -- Only photos that really exist count towards the score.
  select count(*) into v_live from unnest(coalesce(new.photo_urls, '{}')) x
   where exists (select 1 from public.media_objects m where m.id::text = x and m.status = 'approved');
  new.completion_score := public.profile_completion(
    v_live, new.occupation, new.education, new.lifestyle_attributes,
    cardinality(new.languages), cardinality(new.interest_tags), new.bio,
    jsonb_array_length(new.prompts), new.music_linked);
  return new;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261222000000_completion_live_photos', 'Completion % counts only photos that exist and is clamped to 100', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
