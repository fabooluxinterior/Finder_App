-- migration-id: 20270101000000_plans_viewers_spotlight
-- description: Vouby Peek / Vouby Spotlight plan tiers on top of the existing Fast-Track entitlement. Adds plan limits
--   (Free 25 swipes a day and 3 rewinds a month; Peek unlimited swipes, 15 rewinds, 2 district Spotlights, 2 intro notes a
--   week; Spotlight 30 rewinds, 4 Spotlights, 10 notes), "who viewed you" (profile_views, last 24 hours for Peek, all time
--   with a repeat counter for Spotlight), Incognito (Spotlight only) and District Spotlight (30 minutes, first in the swipe
--   deck for that district). Spotlight is offered only in Kochi, Thrissur, Thiruvananthapuram and Kozhikode, and each
--   district switches on automatically once it has 100 active users (opened the app in the last 30 days).
-- tables: public.profiles (new columns), public.spotlight_districts, public.profile_views, public.daily_swipe_usage,
--   public.monthly_rewind_usage, public.spotlight_usage (new). Functions replaced with identical signatures:
--   public.swipe_profile(uuid, swipe_action), public.get_feed(int), public.send_prompt_reply(uuid, text, text).
-- columns-added: profiles.premium_tier (text, nullable), profiles.is_incognito (boolean, default false),
--   profiles.spotlight_district (text, nullable), profiles.spotlight_expires_at (timestamptz, nullable)
-- backward-compat: Additive. Every existing paid subscriber and every trial keeps working: a paid user with no tier is
--   Peek, a trial is Peek. No RPC signature or return shape changes. Older app versions keep working; they see the same
--   deck, and a Free user past 25 swipes gets the existing SWIPE_LIMIT error hint.
-- recovery: Additive, so no data to restore. To undo: restore swipe_profile() from 20261125000000_matches_not_suggested.sql,
--   get_feed() from 20261113000000_suggestions.sql and send_prompt_reply() from 20261111000000_profile_builder.sql; the new
--   tables and columns can be ignored or dropped later with owner approval.
-- user-data: none (viewing history is new data created by the app; nothing existing is read back or changed)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Columns
-- -----------------------------------------------------------------------------
alter table public.profiles add column if not exists premium_tier text;
alter table public.profiles drop constraint if exists profiles_premium_tier_valid;
alter table public.profiles add constraint profiles_premium_tier_valid
  check (premium_tier is null or premium_tier in ('peek', 'spotlight')) not valid;
alter table public.profiles add column if not exists is_incognito boolean not null default false;
alter table public.profiles add column if not exists spotlight_district text;
alter table public.profiles add column if not exists spotlight_expires_at timestamptz;
-- No client grant: these are written only by the webhook (service role) or the functions below.

-- -----------------------------------------------------------------------------
-- 2. Plan tier and limits
-- -----------------------------------------------------------------------------
-- 'free' | 'peek' | 'spotlight'. Paid with no recorded tier (older subscribers) and an active trial are Peek.
create or replace function public.plan_tier(p_uid uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when p.id is null then 'free'
    when p.is_premium and (p.premium_expires_at is null or p.premium_expires_at > now()) and p.premium_tier = 'spotlight'
      then 'spotlight'
    when public.is_premium(p_uid) or public.has_active_trial(p_uid) then 'peek'
    else 'free'
  end
  from (select 1) x left join public.profiles p on p.id = p_uid;
$$;

-- Limits for a tier. null swipes = unlimited.
create or replace function public.plan_limits(p_tier text)
returns table (swipes_per_day int, rewinds_per_month int, spotlights_per_month int, notes_per_week int)
language sql immutable as $$
  select case when p_tier = 'free' then 25 end,
         case p_tier when 'spotlight' then 30 when 'peek' then 15 else 3 end,
         case p_tier when 'spotlight' then 4 when 'peek' then 2 else 0 end,
         case p_tier when 'spotlight' then 10 when 'peek' then 2 else 0 end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Usage tables (readable by their owner, written only by the functions below)
-- -----------------------------------------------------------------------------
create table if not exists public.daily_swipe_usage (
  user_id uuid not null references public.profiles (id) on delete cascade,
  day     date not null,
  used    int  not null default 0 check (used >= 0),
  primary key (user_id, day)
);
create table if not exists public.monthly_rewind_usage (
  user_id uuid not null references public.profiles (id) on delete cascade,
  month   date not null,
  used    int  not null default 0 check (used >= 0),
  primary key (user_id, month)
);
create table if not exists public.spotlight_usage (
  user_id uuid not null references public.profiles (id) on delete cascade,
  month   date not null,
  used    int  not null default 0 check (used >= 0),
  primary key (user_id, month)
);
alter table public.daily_swipe_usage enable row level security;
alter table public.monthly_rewind_usage enable row level security;
alter table public.spotlight_usage enable row level security;
drop policy if exists daily_swipe_usage_own on public.daily_swipe_usage;
drop policy if exists monthly_rewind_usage_own on public.monthly_rewind_usage;
drop policy if exists spotlight_usage_own on public.spotlight_usage;
create policy daily_swipe_usage_own on public.daily_swipe_usage for select to authenticated using (user_id = auth.uid());
create policy monthly_rewind_usage_own on public.monthly_rewind_usage for select to authenticated using (user_id = auth.uid());
create policy spotlight_usage_own on public.spotlight_usage for select to authenticated using (user_id = auth.uid());
revoke insert, update, delete, truncate on public.daily_swipe_usage, public.monthly_rewind_usage, public.spotlight_usage
  from anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. District Spotlight: the four districts, switched on automatically at 100 active users
-- -----------------------------------------------------------------------------
create table if not exists public.spotlight_districts (
  city  text primary key check (city = lower(city)),
  label text not null
);
alter table public.spotlight_districts enable row level security;
drop policy if exists spotlight_districts_read on public.spotlight_districts;
create policy spotlight_districts_read on public.spotlight_districts for select to authenticated using (true);
revoke insert, update, delete, truncate on public.spotlight_districts from anon, authenticated;
insert into public.spotlight_districts (city, label) values
  ('kochi', 'Kochi'), ('thrissur', 'Thrissur'), ('thiruvananthapuram', 'Thiruvananthapuram'), ('kozhikode', 'Kozhikode')
on conflict (city) do nothing;

-- Active = opened the app in the last 30 days.
create or replace function public.district_active_users(p_city text)
returns int language sql stable security definer set search_path = public as $$
  select count(*)::int
    from public.profiles p
    join public.user_presence u on u.user_id = p.id
   where lower(p.city) = lower(p_city) and p.is_onboarded and u.last_active_at > now() - interval '30 days';
$$;

create or replace function public.spotlight_district_live(p_city text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.spotlight_districts d where d.city = lower(btrim(p_city)))
     and public.district_active_users(p_city) >= 100;
$$;

-- What the app needs to decide whether to show Spotlight at all: nothing is shown until a district is live.
create or replace function public.my_spotlight_status()
returns table (tier text, live_districts text[], used int, monthly_limit int, active_district text, active_until timestamptz)
language sql stable security definer set search_path = public as $$
  select public.plan_tier(auth.uid()),
         coalesce((select array_agg(d.label order by d.label) from public.spotlight_districts d
                    where public.district_active_users(d.city) >= 100), '{}'),
         coalesce((select u.used from public.spotlight_usage u
                    where u.user_id = auth.uid() and u.month = date_trunc('month', now())::date), 0),
         (select l.spotlights_per_month from public.plan_limits(public.plan_tier(auth.uid())) l),
         case when p.spotlight_expires_at > now() then p.spotlight_district end,
         case when p.spotlight_expires_at > now() then p.spotlight_expires_at end
    from public.profiles p where p.id = auth.uid();
$$;

-- p_monthly_limit is accepted for the planned client contract but never trusted: the plan decides the limit.
create or replace function public.activate_district_spotlight(target_district text, monthly_limit int default null)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := auth.uid(); v_tier text; v_limit int; v_city text := lower(btrim(coalesce(target_district, '')));
  v_used int; v_until timestamptz;
begin
  if v_me is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  v_tier := public.plan_tier(v_me);
  if v_tier = 'free' then
    raise exception 'District Spotlight needs Vouby Peek or Vouby Spotlight' using errcode = 'P0001', hint = 'PLAN_REQUIRED';
  end if;
  if not public.spotlight_district_live(v_city) then
    raise exception 'Spotlight is not available in that district yet' using errcode = 'P0001', hint = 'DISTRICT_NOT_LIVE';
  end if;
  if exists (select 1 from public.profiles p where p.id = v_me and p.spotlight_expires_at > now()) then
    raise exception 'You already have a Spotlight running' using errcode = 'P0001', hint = 'SPOTLIGHT_ACTIVE';
  end if;
  select l.spotlights_per_month into v_limit from public.plan_limits(v_tier) l;
  if monthly_limit is not null and monthly_limit < v_limit then v_limit := monthly_limit; end if;
  insert into public.spotlight_usage (user_id, month, used)
  values (v_me, date_trunc('month', now())::date, 0) on conflict (user_id, month) do nothing;
  select used into v_used from public.spotlight_usage
   where user_id = v_me and month = date_trunc('month', now())::date for update;
  if v_used >= v_limit then
    raise exception 'No Spotlights left this month' using errcode = 'P0001', hint = 'SPOTLIGHT_LIMIT';
  end if;
  update public.spotlight_usage set used = used + 1 where user_id = v_me and month = date_trunc('month', now())::date;
  v_until := now() + interval '30 minutes';
  update public.profiles set spotlight_district = v_city, spotlight_expires_at = v_until where id = v_me;
  return v_until;
end $$;

-- -----------------------------------------------------------------------------
-- 5. Swipes: Free is capped at 25 a day, counted on the server
-- -----------------------------------------------------------------------------
create or replace function public.swipe_profile(p_target uuid, p_action public.swipe_action)
returns text language plpgsql security definer set search_path = public as $$
declare v_me uuid := auth.uid(); v_reverse public.swipes_and_requests; v_existing public.swipe_action; v_new uuid;
        v_cap int; v_used int;
begin
  if v_me is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  if p_action not in ('pass', 'follow_requested') then
    raise exception 'Invalid swipe action' using errcode = '22023';
  end if;

  select l.swipes_per_day into v_cap from public.plan_limits(public.plan_tier(v_me)) l;
  if v_cap is not null then
    insert into public.daily_swipe_usage (user_id, day, used) values (v_me, current_date, 0)
    on conflict (user_id, day) do nothing;
    select used into v_used from public.daily_swipe_usage where user_id = v_me and day = current_date for update;
    if v_used >= v_cap then
      raise exception 'Daily swipe limit reached' using errcode = 'P0001', hint = 'SWIPE_LIMIT';
    end if;
    update public.daily_swipe_usage set used = used + 1 where user_id = v_me and day = current_date;
  end if;

  if p_action = 'pass' then
    -- A pass older than 7 days expires, so it can be made again.
    delete from public.swipes_and_requests
     where sender_id = v_me and receiver_id = p_target
       and action = 'pass' and created_at < now() - interval '7 days';
    insert into public.swipes_and_requests (sender_id, receiver_id, action)
    values (v_me, p_target, 'pass') on conflict (sender_id, receiver_id) do nothing;
    return 'passed';
  end if;

  -- Already connected (either direction): never create a second row, so the chat can't be duplicated.
  if exists (select 1 from public.swipes_and_requests s
              where s.action = 'accepted'
                and ((s.sender_id = v_me and s.receiver_id = p_target) or (s.sender_id = p_target and s.receiver_id = v_me))) then
    return 'matched';
  end if;

  -- Sending a request: changing your mind about your own earlier pass is allowed.
  delete from public.swipes_and_requests
   where sender_id = v_me and receiver_id = p_target and action = 'pass';

  -- They already asked me: that is a match.
  select * into v_reverse from public.swipes_and_requests
   where sender_id = p_target and receiver_id = v_me and action = 'follow_requested' for update;
  if found then
    update public.swipes_and_requests set action = 'accepted', responded_at = now() where id = v_reverse.id;
    return 'matched';
  end if;

  insert into public.swipes_and_requests (sender_id, receiver_id, action)
  values (v_me, p_target, 'follow_requested')
  on conflict (sender_id, receiver_id) do nothing
  returning id into v_new;
  if v_new is not null then return 'requested'; end if;

  -- Something already exists for this pair: report what is true.
  select action into v_existing from public.swipes_and_requests where sender_id = v_me and receiver_id = p_target;
  return case v_existing when 'follow_requested' then 'requested' when 'accepted' then 'matched' else 'passed' end;
end $$;

-- Rewind: undo your most recent pass (a sent request can't be taken back). Free 3, Peek 15, Spotlight 30 a month.
create or replace function public.rewind_last_pass()
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := auth.uid(); v_limit int; v_used int; v_id uuid; v_target uuid;
  v_month date := date_trunc('month', now())::date;
begin
  if v_me is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  select l.rewinds_per_month into v_limit from public.plan_limits(public.plan_tier(v_me)) l;
  insert into public.monthly_rewind_usage (user_id, month, used) values (v_me, v_month, 0)
  on conflict (user_id, month) do nothing;
  select used into v_used from public.monthly_rewind_usage where user_id = v_me and month = v_month for update;
  if v_used >= v_limit then
    raise exception 'No rewinds left this month' using errcode = 'P0001', hint = 'REWIND_LIMIT';
  end if;
  select s.id, s.receiver_id into v_id, v_target
    from public.swipes_and_requests s
   where s.sender_id = v_me and s.action = 'pass' and s.created_at > now() - interval '24 hours'
   order by s.created_at desc limit 1;
  if v_id is null then return null; end if;
  delete from public.swipes_and_requests where id = v_id and sender_id = v_me and action = 'pass';
  update public.monthly_rewind_usage set used = used + 1 where user_id = v_me and month = v_month;
  return v_target;
end $$;

-- What the deck, the plan sheet and the You tab show.
create or replace function public.my_limits()
returns table (tier text, swipes_left int, rewinds_left int, rewinds_limit int, spotlights_left int, notes_left int, incognito boolean)
language sql stable security definer set search_path = public as $$
  with t as (select public.plan_tier(auth.uid()) as tier),
       l as (select x.* from t, public.plan_limits(t.tier) x)
  select t.tier,
         case when l.swipes_per_day is null then null
              else greatest(0, l.swipes_per_day - coalesce((select u.used from public.daily_swipe_usage u
                                                             where u.user_id = auth.uid() and u.day = current_date), 0)) end,
         greatest(0, l.rewinds_per_month - coalesce((select u.used from public.monthly_rewind_usage u
                    where u.user_id = auth.uid() and u.month = date_trunc('month', now())::date), 0)),
         l.rewinds_per_month,
         greatest(0, l.spotlights_per_month - coalesce((select u.used from public.spotlight_usage u
                    where u.user_id = auth.uid() and u.month = date_trunc('month', now())::date), 0)),
         greatest(0, l.notes_per_week - (select count(*)::int from public.swipes_and_requests s
                    where s.sender_id = auth.uid() and s.intro_text is not null and s.created_at > now() - interval '7 days')),
         coalesce((select p.is_incognito and t.tier = 'spotlight' from public.profiles p where p.id = auth.uid()), false)
    from t, l;
$$;

-- -----------------------------------------------------------------------------
-- 6. Intro notes: 2 a week on Peek, 10 on Spotlight, none on Free
-- -----------------------------------------------------------------------------
create or replace function public.send_prompt_reply(p_receiver uuid, p_prompt_id text, p_text text)
returns text language plpgsql security definer set search_path = public as $$
declare v_me uuid := auth.uid(); v_text text := btrim(coalesce(p_text, '')); v_outcome text; v_cap int;
begin
  if v_me is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  if v_me = p_receiver or public.is_blocked(v_me, p_receiver) then
    raise exception 'Not available' using errcode = 'P0002';
  end if;
  if not exists (select 1 from public.profiles p, jsonb_array_elements(p.prompts) e
                  where p.id = p_receiver and e ->> 'prompt_id' = p_prompt_id) then
    raise exception 'That prompt is no longer on their profile' using errcode = 'P0002';
  end if;
  if char_length(v_text) not between 1 and 150 then
    raise exception 'Replies are 1 to 150 characters' using errcode = '22023';
  end if;
  if public.contains_contact_info(v_text) then
    raise exception 'Replies can''t include phone numbers, handles or links' using errcode = '23514', hint = 'CONTACT_INFO';
  end if;
  select l.notes_per_week into v_cap from public.plan_limits(public.plan_tier(v_me)) l;
  if (select count(*) from public.swipes_and_requests s
       where s.sender_id = v_me and s.intro_text is not null and s.created_at > now() - interval '7 days') >= v_cap then
    raise exception 'No intro notes left this week' using errcode = 'P0001', hint = 'NOTE_LIMIT';
  end if;
  v_outcome := public.swipe_profile(p_receiver, 'follow_requested');
  perform set_config('app.prompt_reply', 'on', true);
  update public.swipes_and_requests set intro_prompt_id = p_prompt_id, intro_text = v_text
   where sender_id = v_me and receiver_id = p_receiver and intro_text is null;
  perform set_config('app.prompt_reply', 'off', true);
  return v_outcome;
end $$;

-- -----------------------------------------------------------------------------
-- 7. Who viewed you
-- -----------------------------------------------------------------------------
create table if not exists public.profile_views (
  id        uuid primary key default gen_random_uuid(),
  viewer_id uuid not null references public.profiles (id) on delete cascade,
  viewed_id uuid not null references public.profiles (id) on delete cascade,
  viewed_at timestamptz not null default now(),
  check (viewer_id <> viewed_id)
);
create index if not exists profile_views_viewed_idx on public.profile_views (viewed_id, viewed_at desc);
create index if not exists profile_views_pair_idx on public.profile_views (viewed_id, viewer_id, viewed_at desc);
alter table public.profile_views enable row level security;
revoke all on public.profile_views from anon, authenticated;

-- Incognito (Spotlight only): the view is simply not recorded.
create or replace function public.record_profile_view(target_user_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_me uuid := auth.uid();
begin
  if v_me is null or target_user_id is null or v_me = target_user_id then return; end if;
  if public.is_blocked(v_me, target_user_id) then return; end if;
  if public.plan_tier(v_me) = 'spotlight'
     and exists (select 1 from public.profiles p where p.id = v_me and p.is_incognito) then
    return;
  end if;
  -- One row per viewer and person per hour, so a repeat counter can't be inflated by re-opening a card.
  if exists (select 1 from public.profile_views v
              where v.viewer_id = v_me and v.viewed_id = target_user_id and v.viewed_at > now() - interval '1 hour') then
    return;
  end if;
  insert into public.profile_views (viewer_id, viewed_id) values (v_me, target_user_id);
end $$;

-- Peek: people who viewed you in the last 24 hours. Spotlight: everyone, with how many times. Free: nobody
-- (the app shows only the count from my_viewer_count()).
create or replace function public.my_profile_viewers()
returns table (viewer_id uuid, full_name text, age smallint, city text, primary_photo text, is_verified boolean,
               view_count int, last_viewed_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.full_name, p.age, p.city, p.photo_urls[1], p.is_verified, count(*)::int, max(v.viewed_at)
    from public.profile_views v
    join public.profiles p on p.id = v.viewer_id
   where v.viewed_id = auth.uid()
     and public.plan_tier(auth.uid()) in ('peek', 'spotlight')
     and (public.plan_tier(auth.uid()) = 'spotlight' or v.viewed_at > now() - interval '24 hours')
     and not public.is_blocked(auth.uid(), v.viewer_id)
   group by p.id, p.full_name, p.age, p.city, p.photo_urls[1], p.is_verified
   order by max(v.viewed_at) desc
   limit 200;
$$;

-- The badge and the locked teaser: how many different people viewed you in the last 24 hours.
create or replace function public.my_viewer_count()
returns int language sql stable security definer set search_path = public as $$
  select count(distinct v.viewer_id)::int
    from public.profile_views v
   where v.viewed_id = auth.uid() and v.viewed_at > now() - interval '24 hours'
     and not public.is_blocked(auth.uid(), v.viewer_id);
$$;

create or replace function public.set_incognito(p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  if p_on and public.plan_tier(auth.uid()) <> 'spotlight' then
    raise exception 'Incognito needs Vouby Spotlight' using errcode = 'P0001', hint = 'PLAN_REQUIRED';
  end if;
  update public.profiles set is_incognito = coalesce(p_on, false) where id = auth.uid();
end $$;

-- -----------------------------------------------------------------------------
-- 8. Deck: a running District Spotlight comes first for people in that district
-- -----------------------------------------------------------------------------
create or replace function public.get_feed(p_limit int default 20)
returns table (id uuid, full_name text, age smallint, city text, bio text, primary_photo text,
               is_premium boolean, is_verified boolean, photo_count int,
               photo_urls text[], prompts jsonb, interest_tags text[], occupation text, education text,
               height_cm int, gender text, pronouns text, languages text[], lifestyle_attributes jsonb,
               music_top_artists jsonb, shared_artist_ids text[], shared_interest_count int)
language sql stable security definer set search_path = public as $$
  with me as (select p.id, lower(p.city) as city, p.music_artist_ids, p.interest_tags
                from public.profiles p where p.id = auth.uid())
  select p.id, p.full_name, p.age, p.city, p.bio, p.photo_urls[1], public.is_premium(p.id), p.is_verified,
         cardinality(p.photo_urls), p.photo_urls, p.prompts, p.interest_tags, p.occupation, p.education,
         p.height_cm, p.gender, p.pronouns, p.languages, p.lifestyle_attributes, p.music_top_artists,
         array(select unnest(p.music_artist_ids) intersect select unnest(me.music_artist_ids)),
         (select count(*)::int from (select unnest(p.interest_tags) intersect select unnest(me.interest_tags)) s)
    from public.profiles p, me
   where p.id <> me.id
     and p.is_onboarded
     and cardinality(p.photo_urls) >= 4
     and not p.hidden_pending_review
     and not public.is_blocked(me.id, p.id)
     and public.prefs_match(me.id, p.id)
     and not exists (
       select 1 from public.swipes_and_requests s
        where s.sender_id = me.id and s.receiver_id = p.id
          and not (s.action = 'pass' and s.created_at < now() - interval '7 days'))
     and not exists (
       select 1 from public.swipes_and_requests s
        where s.sender_id = p.id and s.receiver_id = me.id and s.action in ('accepted', 'rejected'))
   order by
     (p.spotlight_expires_at > now() and lower(p.spotlight_district) = me.city) desc,
     (public.is_premium(p.id) and lower(p.city) = me.city) desc,
     (lower(p.city) = me.city) desc,
     exists (select 1 from public.swipes_and_requests s
              where s.sender_id = p.id and s.receiver_id = me.id and s.action = 'follow_requested') desc,
     cardinality(array(select unnest(p.music_artist_ids) intersect select unnest(me.music_artist_ids))) desc,
     p.created_at desc
   limit least(greatest(p_limit, 1), 50);
$$;

-- -----------------------------------------------------------------------------
-- 9. Permissions
-- -----------------------------------------------------------------------------
revoke all on function public.plan_tier(uuid), public.plan_limits(text), public.district_active_users(text),
  public.spotlight_district_live(text), public.my_spotlight_status(), public.activate_district_spotlight(text, int),
  public.rewind_last_pass(), public.my_limits(), public.record_profile_view(uuid), public.my_profile_viewers(),
  public.my_viewer_count(), public.set_incognito(boolean) from public, anon;
grant execute on function public.my_spotlight_status(), public.activate_district_spotlight(text, int),
  public.rewind_last_pass(), public.my_limits(), public.record_profile_view(uuid), public.my_profile_viewers(),
  public.my_viewer_count(), public.set_incognito(boolean) to authenticated;
-- plan_tier / plan_limits / district_* run inside the definer functions only.

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20270101000000_plans_viewers_spotlight',
        'Peek and Spotlight plan tiers, swipe/rewind/note limits, who viewed you, Incognito and District Spotlight (4 districts, live at 100 active users)',
        array['public.profiles', 'public.spotlight_districts', 'public.profile_views', 'public.daily_swipe_usage',
              'public.monthly_rewind_usage', 'public.spotlight_usage'],
        array['profiles.premium_tier', 'profiles.is_incognito', 'profiles.spotlight_district', 'profiles.spotlight_expires_at'])
on conflict (migration_id) do nothing;
