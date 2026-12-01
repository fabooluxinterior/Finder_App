-- migration-id: 20261227000000_premium_management
-- description: Admin-granted complimentary Premium (3 months, 6 months, 1 year, lifetime) kept separate from paid subscriptions, with a full
--   history, server-side expiry, an owner-only "my premium" read, and the admin RPCs for the dashboard.
-- tables: public.comp_premium (new), public.comp_premium_events (new)
-- columns-added: none (no existing table is changed)
-- backward-compat: Additive. Paid subscriptions (profiles.is_premium / premium_expires_at, written by the RevenueCat webhook) are never read for
--   writing or changed. public.is_premium(uuid) keeps its signature and its paid logic; it additionally returns true for a person's OWN
--   valid complimentary grant (and for service-role/cron callers), so every existing "needs Fast-Track" check works for them. For any OTHER
--   person it still answers from the paid plan only, so the feed, search and ranking never reveal a private complimentary grant.
-- recovery: update public.comp_premium set status = 'revoked' ... (history rows are kept); the previous is_premium body is the paid expression
--   in 20261107000000_init_finder.sql.
-- user-data: none changed.
-- =============================================================================

create table if not exists public.comp_premium (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id) on delete cascade,
  duration      text not null check (duration in ('3m', '6m', '1y', 'life')),
  granted_at    timestamptz not null default now(),
  expires_at    timestamptz,
  granted_by    uuid,
  status        text not null default 'active' check (status in ('active', 'revoked', 'expired')),
  revoked_at    timestamptz,
  revoked_by    uuid,
  revoke_reason text check (revoke_reason is null or char_length(revoke_reason) <= 300),
  check ((duration = 'life') = (expires_at is null))
);
create unique index if not exists comp_premium_one_active on public.comp_premium (user_id) where status = 'active';
create index if not exists comp_premium_status_exp on public.comp_premium (status, expires_at);
create index if not exists comp_premium_user on public.comp_premium (user_id, granted_at desc);
alter table public.comp_premium enable row level security;
revoke all on public.comp_premium from public, anon, authenticated;

create table if not exists public.comp_premium_events (
  id              bigint generated always as identity primary key,
  grant_id        uuid,
  user_id         uuid not null,
  event           text not null check (event in ('granted', 'revoked', 'expired')),
  duration        text,
  expires_at      timestamptz,
  actor_id        uuid,
  reason          text,
  previous_status text,
  new_status      text,
  created_at      timestamptz not null default now()
);
create index if not exists comp_premium_events_user on public.comp_premium_events (user_id, created_at desc);
alter table public.comp_premium_events enable row level security;
revoke all on public.comp_premium_events from public, anon, authenticated;

-- Internal: is this person's complimentary grant valid right now (the server clock decides, never the app).
create or replace function public.comp_premium_active(p_uid uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.comp_premium c
                  where c.user_id = p_uid and c.status = 'active' and (c.expires_at is null or c.expires_at > now()));
$$;
revoke execute on function public.comp_premium_active(uuid) from public, anon, authenticated;

-- Same paid logic as before. A complimentary grant counts only for the person's own checks (and service-role/cron callers),
-- so other people's feeds and rankings can never reveal it.
create or replace function public.is_premium(p_uid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(
           (select p.is_premium and (p.premium_expires_at is null or p.premium_expires_at > now())
              from public.profiles p where p.id = p_uid),
           false)
      or (public.comp_premium_active(p_uid) and (auth.uid() is null or auth.uid() = p_uid));
$$;

-- Marks grants whose time ran out as expired and writes the history. Safe to call any time.
create or replace function public.expire_comp_premium()
returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare n integer;
begin
  with e as (
    update public.comp_premium set status = 'expired'
     where status = 'active' and expires_at is not null and expires_at <= now()
    returning id, user_id, duration, expires_at),
  i as (
    insert into public.comp_premium_events (grant_id, user_id, event, duration, expires_at, actor_id, reason, previous_status, new_status)
    select id, user_id, 'expired', duration, expires_at, null, 'Time ran out', 'active', 'expired' from e
    returning 1)
  select count(*) into n from i;
  return n;
end $$;
revoke execute on function public.expire_comp_premium() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- Admin RPCs (admin role + 2-step sign-in checked by is_staff('admin'))
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.admin_grant_premium(p_users uuid[], p_duration text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid; v_exp timestamptz; v_id uuid; v_ok int := 0; v_skip jsonb := '[]'::jsonb; v_users uuid[];
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_duration is null or p_duration not in ('3m', '6m', '1y', 'life') then
    raise exception 'Choose 3 months, 6 months, 1 year or lifetime' using errcode = '22023'; end if;
  select coalesce(array_agg(distinct x), '{}') into v_users from unnest(coalesce(p_users, '{}')) x;
  if cardinality(v_users) = 0 or cardinality(v_users) > 100 then
    raise exception 'Select between 1 and 100 people' using errcode = '22023'; end if;
  perform public.expire_comp_premium();
  v_exp := case p_duration when '3m' then now() + interval '3 months' when '6m' then now() + interval '6 months'
                           when '1y' then now() + interval '12 months' else null end;
  foreach u in array v_users loop
    if not exists (select 1 from public.profiles where id = u) then
      v_skip := v_skip || jsonb_build_object('user_id', u, 'reason', 'unknown_user'); continue; end if;
    if exists (select 1 from public.comp_premium where user_id = u and status = 'active') then
      v_skip := v_skip || jsonb_build_object('user_id', u, 'reason', 'already_active'); continue; end if;
    insert into public.comp_premium (user_id, duration, expires_at, granted_by) values (u, p_duration, v_exp, auth.uid()) returning id into v_id;
    insert into public.comp_premium_events (grant_id, user_id, event, duration, expires_at, actor_id, previous_status, new_status)
      values (v_id, u, 'granted', p_duration, v_exp, auth.uid(), null, 'active');
    insert into public.access_audit_log (actor_id, action, target_type, target_id, reason)
      values (auth.uid(), 'premium_granted', 'user', u::text, p_duration);
    v_ok := v_ok + 1;
  end loop;
  return jsonb_build_object('granted', v_ok, 'skipped', v_skip);
end $$;

create or replace function public.admin_revoke_premium(p_user uuid, p_reason text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare g public.comp_premium%rowtype;
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_reason is null or char_length(btrim(p_reason)) < 3 or char_length(p_reason) > 300 then
    raise exception 'A reason of 3 to 300 characters is required' using errcode = '22023'; end if;
  perform public.expire_comp_premium();
  select * into g from public.comp_premium where user_id = p_user and status = 'active' for update;
  if not found then raise exception 'This person has no active complimentary Premium' using errcode = 'P0001'; end if;
  update public.comp_premium set status = 'revoked', revoked_at = now(), revoked_by = auth.uid(), revoke_reason = btrim(p_reason) where id = g.id;
  insert into public.comp_premium_events (grant_id, user_id, event, duration, expires_at, actor_id, reason, previous_status, new_status)
    values (g.id, g.user_id, 'revoked', g.duration, g.expires_at, auth.uid(), btrim(p_reason), 'active', 'revoked');
  insert into public.access_audit_log (actor_id, action, target_type, target_id, reason)
    values (auth.uid(), 'premium_revoked', 'user', p_user::text, btrim(p_reason));
end $$;

-- Counters for the Premium overview. Counts people by their most recent grant.
create or replace function public.admin_premium_overview()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return (
    with latest as (select distinct on (user_id) * from public.comp_premium order by user_id, granted_at desc),
    s as (select l.*, (l.status = 'active' and (l.expires_at is null or l.expires_at > now())) as live from latest l)
    select jsonb_build_object(
      'total',   count(*),
      'active',  count(*) filter (where live),
      'expired', count(*) filter (where not live and status <> 'revoked'),
      'revoked', count(*) filter (where status = 'revoked'),
      'lifetime', count(*) filter (where live and expires_at is null),
      'expiring_soon', count(*) filter (where live and expires_at is not null and expires_at <= now() + interval '30 days'),
      'recent',  count(*) filter (where granted_at > now() - interval '7 days'))
    from s);
end $$;

create or replace function public.admin_premium_list(
  p_query text default null, p_filter text default 'all', p_sort text default 'expiry', p_offset int default 0, p_limit int default 25)
returns table (user_id uuid, name text, phone_masked text, duration text, status text, granted_at timestamptz,
               expires_at timestamptz, granted_by_email text, total bigint)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    with latest as (select distinct on (c.user_id) c.* from public.comp_premium c order by c.user_id, c.granted_at desc),
    d as (
      select l.user_id, p.full_name as name,
             case when nullif(to_jsonb(au) ->> 'phone', '') is null then null
                  else '••••• ' || right(to_jsonb(au) ->> 'phone', 4) end as phone_masked,
             l.duration, l.granted_at, l.expires_at,
             to_jsonb(gb) ->> 'email' as by_email,
             case when l.status = 'revoked' then 'revoked'
                  when l.status = 'expired' or (l.expires_at is not null and l.expires_at <= now()) then 'expired'
                  when l.expires_at is null then 'life'
                  when l.expires_at <= now() + interval '30 days' then 'soon'
                  else 'active' end as st
        from latest l
        join public.profiles p on p.id = l.user_id
        left join auth.users au on au.id = l.user_id
        left join auth.users gb on gb.id = l.granted_by
       where (p_query is null or btrim(p_query) = ''
              or position(lower(btrim(p_query)) in lower(p.full_name)) > 0
              or position(lower(btrim(p_query)) in lower(l.user_id::text)) > 0))
    select d.user_id, d.name, d.phone_masked, d.duration, d.st, d.granted_at, d.expires_at, d.by_email, count(*) over ()
      from d
     where case coalesce(p_filter, 'all')
             when 'all' then true
             when 'active' then d.st in ('active', 'soon', 'life')
             when 'expired' then d.st in ('expired', 'revoked')
             when 'lifetime' then d.st = 'life'
             when '3m' then d.duration = '3m' when '6m' then d.duration = '6m' when '1y' then d.duration = '1y'
             else true end
     order by case when p_sort = 'name' then d.name end asc,
              case when p_sort = 'granted' then d.granted_at end desc,
              case when coalesce(p_sort, 'expiry') = 'expiry' then coalesce(d.expires_at, 'infinity'::timestamptz) end asc,
              d.name asc
     offset greatest(coalesce(p_offset, 0), 0) limit least(greatest(coalesce(p_limit, 25), 1), 100);
end $$;

create or replace function public.admin_premium_history(p_user uuid default null, p_offset int default 0, p_limit int default 50)
returns table (id bigint, at timestamptz, user_id uuid, name text, event text, duration text, expires_at timestamptz,
               actor_email text, reason text, previous_status text, new_status text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    select e.id, e.created_at, e.user_id, p.full_name, e.event, e.duration, e.expires_at,
           to_jsonb(a) ->> 'email', e.reason, e.previous_status, e.new_status
      from public.comp_premium_events e
      left join public.profiles p on p.id = e.user_id
      left join auth.users a on a.id = e.actor_id
     where p_user is null or e.user_id = p_user
     order by e.created_at desc, e.id desc
     offset greatest(coalesce(p_offset, 0), 0) limit least(greatest(coalesce(p_limit, 50), 1), 200);
end $$;

-- People search for the grant dialog.
create or replace function public.admin_premium_candidates(p_query text)
returns table (user_id uuid, name text, city text, has_active boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_query is null or char_length(btrim(p_query)) < 2 then return; end if;
  return query
    select p.id, p.full_name, p.city,
           exists (select 1 from public.comp_premium c where c.user_id = p.id and c.status = 'active'
                    and (c.expires_at is null or c.expires_at > now()))
      from public.profiles p
     where position(lower(btrim(p_query)) in lower(p.full_name)) > 0
        or position(lower(btrim(p_query)) in lower(p.id::text)) > 0
     order by p.full_name limit 20;
end $$;

-- The signed-in person's OWN complimentary Premium (empty when none). Nobody can read another person's.
create or replace function public.my_premium()
returns table (active boolean, duration text, expires_at timestamptz, lifetime boolean)
language sql stable security definer set search_path = public, pg_temp as $$
  select true, c.duration, c.expires_at, c.expires_at is null
    from public.comp_premium c
   where c.user_id = auth.uid() and c.status = 'active' and (c.expires_at is null or c.expires_at > now())
   limit 1;
$$;

revoke execute on function public.admin_grant_premium(uuid[], text), public.admin_revoke_premium(uuid, text), public.admin_premium_overview(),
  public.admin_premium_list(text, text, text, int, int), public.admin_premium_history(uuid, int, int),
  public.admin_premium_candidates(text), public.my_premium() from public, anon;
grant execute on function public.admin_grant_premium(uuid[], text), public.admin_revoke_premium(uuid, text), public.admin_premium_overview(),
  public.admin_premium_list(text, text, text, int, int), public.admin_premium_history(uuid, int, int),
  public.admin_premium_candidates(text), public.my_premium() to authenticated;

-- Expiry runs on the server every 15 minutes even if nobody opens the dashboard (access is also checked by time on every call).
do $$ begin
  perform cron.schedule('vouby-comp-premium-expiry', '*/15 * * * *', 'select public.expire_comp_premium()');
exception when others then
  raise notice 'pg_cron is not available here (%); schedule expire_comp_premium() elsewhere', sqlerrm;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261227000000_premium_management', 'Complimentary Premium grants, history, admin RPCs and owner-only read',
        array['public.comp_premium', 'public.comp_premium_events'], array[]::text[])
on conflict (migration_id) do nothing;
