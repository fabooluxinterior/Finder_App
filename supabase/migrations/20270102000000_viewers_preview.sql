-- migration-id: 20270102000000_viewers_preview
-- description: A new "who viewed you" function, my_profile_viewers_v2(), that also answers Free accounts. The
--   Viewed-you tab can then show a Free person who viewed them (name, age, city, job, time, photo) as a blurred,
--   non-openable row with a plan button, instead of placeholder tiles. Adds the viewer's occupation for every plan.
--   Free sees the last 24 hours only, with no repeat counter and no viewer id, so a Free account cannot open that
--   profile or send a request from it. Peek stays at 24 hours; Spotlight stays all-time with the repeat counter.
-- tables: none (reads public.profile_views and public.profiles)
-- columns-added: none
-- backward-compat: Additive. my_profile_viewers() and my_viewer_count() keep their signatures and behaviour (Free still
--   gets an empty list from the old function), so older app versions work exactly as before.
-- recovery: Additive, so no data to restore. To undo: drop function public.my_profile_viewers_v2().
-- user-data: none
-- =============================================================================

-- Free and Peek: last 24 hours. Spotlight: everyone, with how many times. Free rows carry no viewer_id and no count.
create or replace function public.my_profile_viewers_v2()
returns table (viewer_id uuid, full_name text, age smallint, city text, occupation text, primary_photo text,
               is_verified boolean, view_count int, last_viewed_at timestamptz, is_preview boolean)
language sql stable security definer set search_path = public as $$
  with tier as (select public.plan_tier(auth.uid()) as t)
  select case when tier.t = 'free' then null else p.id end,
         p.full_name, p.age, p.city, p.occupation, p.photo_urls[1], p.is_verified,
         case when tier.t = 'spotlight' then count(*)::int else 1 end,
         max(v.viewed_at),
         tier.t = 'free'
    from public.profile_views v
    join public.profiles p on p.id = v.viewer_id
    cross join tier
   where v.viewed_id = auth.uid()
     and auth.uid() is not null
     and (tier.t = 'spotlight' or v.viewed_at > now() - interval '24 hours')
     and not public.is_blocked(auth.uid(), v.viewer_id)
   group by p.id, p.full_name, p.age, p.city, p.occupation, p.photo_urls[1], p.is_verified, tier.t
   order by max(v.viewed_at) desc
   limit 200;
$$;

revoke all on function public.my_profile_viewers_v2() from public, anon;
grant execute on function public.my_profile_viewers_v2() to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20270102000000_viewers_preview',
        'my_profile_viewers_v2(): who viewed you for every plan; Free gets a blurred preview with no viewer id',
        array['public.profile_views', 'public.profiles'],
        array[]::text[])
on conflict (migration_id) do nothing;
