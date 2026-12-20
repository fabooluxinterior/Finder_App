\set ON_ERROR_STOP 1
-- Demo plan purchases: server-controlled, time-limited, no self-granting, never shortens or lowers a longer paid plan.
insert into auth.users select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid from generate_series(1,4) i;
insert into public.profile_dob (user_id, dob) select id, date '2000-01-15' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, avatar_urls)
  select id, 'User '||right(id::text,2), 25, 'Kochi', '', array[gen_random_uuid()::text] from auth.users;
-- 04 holds a real Spotlight that runs 200 days
update public.profiles set is_premium = true, premium_expires_at = now() + interval '200 days', premium_tier = 'spotlight'
  where id = '00000000-0000-0000-0000-000000000004';

create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label || ' -> ' || sqlerrm; end $$;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal1')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.demo_activate_plan('peek')$$, 'refused while payments are live');
reset role;
insert into public.app_private_settings (key, value) values ('payments_demo_until', to_char(now() at time zone 'utc', 'YYYY-MM-DD'))
  on conflict (key) do update set value = excluded.value;
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.demo_activate_plan('gold')$$, 'unknown plan refused');
select pg_temp.expect_fail($$select public.demo_activate_plan(null)$$, 'null plan refused');
select pg_temp.expect_fail($$update public.profiles set premium_tier = 'spotlight' where id = auth.uid()$$, 'no self-granting a tier');

-- Peek
select public.demo_activate_plan('peek');
select pg_temp.expect((select tier from public.my_limits()) = 'peek', 'Peek bought: tier is peek');
select pg_temp.expect((select swipes_left from public.my_limits()) is null, 'Peek: unlimited swipes');
select pg_temp.expect((select premium_expires_at from public.profiles where id = auth.uid()) between now() + interval '29 days' and now() + interval '31 days', 'for 30 days');
-- Spotlight (an upgrade from Peek)
select public.demo_activate_plan('spotlight');
select pg_temp.expect((select tier from public.my_limits()) = 'spotlight', 'Spotlight bought: tier is spotlight');
select pg_temp.expect((select rewinds_limit from public.my_limits()) = 50, 'Spotlight: 50 rewinds');
-- Asking for Peek while Spotlight is running changes nothing (no duplicate or lower plan)
select public.demo_activate_plan('peek');
select pg_temp.expect((select tier from public.my_limits()) = 'spotlight', 'Peek while on Spotlight changes nothing');

-- 02: Spotlight straight away
select pg_temp.as_user('02');
select public.demo_activate_plan('spotlight');
select pg_temp.expect((select tier from public.my_limits()) = 'spotlight', 'Spotlight on a fresh account');

-- 04: a longer real Spotlight is never shortened or lowered
select pg_temp.as_user('04');
select public.demo_activate_plan('peek');
select pg_temp.expect((select tier from public.my_limits()) = 'spotlight', 'a longer Spotlight stays Spotlight');
select pg_temp.expect((select premium_expires_at from public.profiles where id = auth.uid()) > now() + interval '190 days', 'and keeps its end date');
reset role;
select pg_temp.expect((select count(*) from public.security_events where kind = 'demo_plan_activated') >= 3, 'each real activation is logged (duplicates are not)');
-- window closed again
update public.app_private_settings set value = '2000-01-01' where key = 'payments_demo_until';
set role authenticated;
select pg_temp.as_user('03');
select pg_temp.expect_fail($$select public.demo_activate_plan('peek')$$, 'refused once the window closes');
select 'demo plan checks passed';
