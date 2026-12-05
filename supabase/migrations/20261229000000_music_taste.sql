-- migration-id: 20261229000000_music_taste
-- description: "Music Taste": a person picks up to 6 favourite artists and 6 songs (searched on the phone through Apple's public
--   iTunes Search API; artist photos from Wikimedia with credits). Stored as a small sanitised JSON next to the profile. Replaces
--   the Spotify connect screen in the app; the old Spotify data and functions are left untouched for older app versions.
-- tables: public.profiles (one new column)
-- columns-added: profiles.music_taste (jsonb, default empty lists)
-- backward-compat: Additive only. No existing function, column or row is changed; get_profile_card / get_feed keep their shape.
-- recovery: Additive, so there is nothing to restore; older app versions ignore the column.
--   To undo: drop function public.save_music_taste(jsonb, jsonb), public.music_taste_of(uuid), public.normalize_music_taste(jsonb, jsonb);
--   the column can stay (unused).
-- user-data: optional (asked during profile creation, editable later; nobody is blocked or re-prompted for it)
-- =============================================================================

alter table public.profiles
  add column if not exists music_taste jsonb not null default '{"artists":[],"songs":[]}';

-- Keeps only safe fields: every URL must be https on the expected host, text is length-capped, at most 6 of each.
create or replace function public.normalize_music_taste(p_artists jsonb, p_songs jsonb)
returns jsonb language sql immutable set search_path = public as $$
  select jsonb_build_object(
    'artists', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x ->> 'id',
               'name', left(x ->> 'name', 80),
               'photo', case when (x ->> 'photo') ~ '^https://upload\.wikimedia\.org/[A-Za-z0-9/_%.,()~-]{1,250}$' then x ->> 'photo' end,
               'credit', nullif(left(coalesce(x ->> 'credit', ''), 120), ''),
               'license', nullif(left(coalesce(x ->> 'license', ''), 40), ''),
               'source', case when (x ->> 'source') ~ '^https://([a-z]+\.)?(wikimedia|wikipedia)\.org/[^[:space:]"<>]{1,250}$' then x ->> 'source' end)
             order by ord)
        from jsonb_array_elements(coalesce(p_artists, '[]')) with ordinality t(x, ord)
       where ord <= 6 and jsonb_typeof(x) = 'object'
         and (x ->> 'id') ~ '^[A-Za-z0-9:_-]{1,40}$' and coalesce(x ->> 'name', '') <> ''), '[]'),
    'songs', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x ->> 'id',
               'name', left(x ->> 'name', 120),
               'artist', left(coalesce(x ->> 'artist', ''), 120),
               'art', case when (x ->> 'art') ~ '^https://[A-Za-z0-9.-]+\.mzstatic\.com/[^[:space:]"<>]{1,250}$' then x ->> 'art' end,
               'url', case when (x ->> 'url') ~ '^https://(music|itunes)\.apple\.com/[^[:space:]"<>]{1,250}$' then x ->> 'url' end)
             order by ord)
        from jsonb_array_elements(coalesce(p_songs, '[]')) with ordinality t(x, ord)
       where ord <= 6 and jsonb_typeof(x) = 'object'
         and (x ->> 'id') ~ '^[A-Za-z0-9:_-]{1,40}$' and coalesce(x ->> 'name', '') <> ''), '[]'));
$$;

-- The owner saves their picks (replaces their own list only).
create or replace function public.save_music_taste(p_artists jsonb, p_songs jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  perform public.enforce_rate_limit('save_music_taste', 60, interval '1 hour');
  if p_artists is not null and jsonb_typeof(p_artists) <> 'array'
     or p_songs is not null and jsonb_typeof(p_songs) <> 'array' then
    raise exception 'Invalid list' using errcode = '22023';
  end if;
  v := public.normalize_music_taste(p_artists, p_songs);
  update public.profiles
     set music_taste = v,
         -- feeds the existing "music" 5% of the completion score (also true for people who connected Spotify before)
         music_linked = (jsonb_array_length(v -> 'artists') + jsonb_array_length(v -> 'songs') > 0)
                        or exists (select 1 from public.music_accounts a where a.user_id = auth.uid())
   where id = auth.uid();
end $$;

-- Reading: your own list, or someone else's under the same visibility rules as their profile card.
create or replace function public.music_taste_of(p_user uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((
    select p.music_taste
      from public.profiles p
     where p.id = p_user and auth.uid() is not null
       and (p.id = auth.uid() or (not public.is_blocked(auth.uid(), p.id) and not p.hidden_pending_review))
  ), '{"artists":[],"songs":[]}'::jsonb);
$$;

revoke all on function public.normalize_music_taste(jsonb, jsonb), public.save_music_taste(jsonb, jsonb), public.music_taste_of(uuid) from public, anon;
grant execute on function public.save_music_taste(jsonb, jsonb), public.music_taste_of(uuid) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261229000000_music_taste',
        'Music Taste picks (artists + songs) stored on the profile; replaces the Spotify connect screen in the app',
        array['public.profiles'], array['profiles.music_taste'])
on conflict (migration_id) do nothing;
