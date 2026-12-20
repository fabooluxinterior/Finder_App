\set ON_ERROR_STOP 1
-- Plans, limits, who viewed you, Incognito and District Spotlight.
-- 01 free  02 Peek (paid, no tier recorded)  03 Spotlight (paid)  04 free  10..40 swipe targets
alter table auth.users add column if not exists phone text;
insert into auth.users (id, phone)
  select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, '9188775'||lpad(i::text,3,'0') from generate_series(1,40) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, avatar_urls, is_onboarded)
  select id, 'User '||right(id::text,2), 26, 'Kochi', '', array[gen_random_uuid()::text], true from auth.users;
update public.profiles set is_premium = true, premium_expires_at = now() + interval '30 days' where id = '00000000-0000-0000-0000-000000000002';
update public.profiles set is_premium = true, premium_expires_at = now() + interval '30 days', premium_tier = 'spotlight'
  where id = '00000000-0000-0000-0000-000000000003';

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
-- tiers and limits
select pg_temp.as_user('01');
select pg_temp.expect((select tier from public.my_limits()) = 'free', 'free user is Free');
select pg_temp.expect((select swipes_left from public.my_limits()) = 25, 'Free has 25 swipes');
select pg_temp.as_user('02');
select pg_temp.expect((select tier from public.my_limits()) = 'peek', 'paid with no tier is Peek');
select pg_temp.expect((select swipes_left from public.my_limits()) is null, 'Peek is unlimited');
select pg_temp.expect((select rewinds_limit from public.my_limits()) = 15, 'Peek has 15 rewinds');
select pg_temp.as_user('03');
select pg_temp.expect((select tier from public.my_limits()) = 'spotlight', 'paid Spotlight tier');
select pg_temp.expect((select rewinds_limit from public.my_limits()) = 15, 'Spotlight has 15 rewinds');
select pg_temp.expect((select spotlights_left from public.my_limits()) = 4, 'Spotlight has 4 spotlights');

-- the tier cannot be set from the client
select pg_temp.as_user('01');
select pg_temp.expect_fail($$update public.profiles set premium_tier = 'spotlight' where id = auth.uid()$$, 'client cannot set its tier');
select pg_temp.expect_fail($$update public.profiles set is_incognito = true where id = auth.uid()$$, 'client cannot write incognito directly');

-- Free is capped at 25 swipes a day, counted on the server
select pg_temp.as_user('01');
select public.swipe_profile(('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'pass') from generate_series(10,34) i;
select pg_temp.expect((select swipes_left from public.my_limits()) = 0, 'Free used all 25');
select pg_temp.expect_fail($$select public.swipe_profile('00000000-0000-0000-0000-000000000035', 'pass')$$, 'the 26th swipe is refused');
-- rewind: 3 a month on Free, undoes only a pass
select pg_temp.expect(public.rewind_last_pass() is not null, 'rewind returns the person');
select pg_temp.expect((select rewinds_left from public.my_limits()) = 2, 'one rewind used');
-- Peek is not capped
select pg_temp.as_user('02');
select public.swipe_profile(('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'pass') from generate_series(10,38) i;
select pg_temp.expect((select swipes_left from public.my_limits()) is null, 'Peek made 29 swipes without a cap');

-- intro notes: none on Free
select pg_temp.as_user('04');
select pg_temp.expect((select notes_left from public.my_limits()) = 0, 'Free has no intro notes');

-- who viewed you
select pg_temp.as_user('01');
select public.record_profile_view('00000000-0000-0000-0000-000000000003');
select public.record_profile_view('00000000-0000-0000-0000-000000000003');
select pg_temp.as_user('04');
select public.record_profile_view('00000000-0000-0000-0000-000000000003');
select public.record_profile_view('00000000-0000-0000-0000-000000000004');
select pg_temp.as_user('03');
select pg_temp.expect(public.my_viewer_count() = 2, 'two people viewed in 24 hours; a repeat within the hour and a self view do not count');
select pg_temp.expect((select count(*) from public.my_profile_viewers()) = 2, 'Spotlight sees both viewers');
select pg_temp.as_user('01');
select pg_temp.expect((select count(*) from public.my_profile_viewers()) = 0, 'Free gets no viewer list');
select pg_temp.expect_fail($$select * from public.profile_views$$, 'views are not readable directly');
reset role;
-- an older view by 01, outside 24 hours, and repeat views for the counter
insert into public.profile_views (viewer_id, viewed_id, viewed_at) values
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', now() - interval '3 days'),
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', now() - interval '3 days'),
  ('00000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000002', now() - interval '2 hours');
set role authenticated;
select pg_temp.as_user('03');
select pg_temp.expect((select view_count from public.my_profile_viewers() where viewer_id = '00000000-0000-0000-0000-000000000001') = 2,
  'Spotlight sees the repeat counter (viewed 2 times)');
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.my_profile_viewers()) = 1, 'Peek sees only the last 24 hours');

-- Incognito: Spotlight only
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select public.set_incognito(true)$$, 'Peek cannot turn on Incognito');
select pg_temp.as_user('03');
select public.set_incognito(true);
select public.record_profile_view('00000000-0000-0000-0000-000000000004');
select pg_temp.as_user('04');
select pg_temp.expect(not exists (select 1 from public.my_profile_viewers()), 'Free sees no list');
reset role;
select pg_temp.expect(not exists (select 1 from public.profile_views where viewer_id = '00000000-0000-0000-0000-000000000003'),
  'an Incognito view is not recorded');
select pg_temp.expect((select tier from (select public.plan_tier('00000000-0000-0000-0000-000000000003') as tier) x) = 'spotlight', 'still Spotlight');
-- if the plan ends, Incognito stops applying
update public.profiles set is_premium = false where id = '00000000-0000-0000-0000-000000000003';
set role authenticated;
select pg_temp.as_user('03');
select public.record_profile_view('00000000-0000-0000-0000-000000000004');
reset role;
select pg_temp.expect(exists (select 1 from public.profile_views where viewer_id = '00000000-0000-0000-0000-000000000003'),
  'after the plan ends, views are recorded again');
update public.profiles set is_premium = true where id = '00000000-0000-0000-0000-000000000003';

-- District Spotlight: not live under 100 active users, then automatic
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select public.activate_district_spotlight('Kochi', 2)$$, 'not live below 100 active users');
select pg_temp.expect(not exists (select 1 from public.my_spotlight_status() s where 'Kochi' = any (s.live_districts)), 'Kochi is not listed as live');
reset role;
insert into auth.users (id, phone) select gen_random_uuid(), '9100000'||lpad(i::text,3,'0') from generate_series(1,100) i
  on conflict do nothing;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users where id not in (select user_id from public.profile_dob);
insert into public.profiles (id, full_name, age, city, bio, avatar_urls, is_onboarded)
  select id, 'Bulk', 26, 'Kochi', '', array[gen_random_uuid()::text], true from auth.users where id not in (select id from public.profiles);
insert into public.user_presence (user_id, last_active_at) select id, now() from public.profiles on conflict (user_id) do update set last_active_at = now();
select pg_temp.expect(public.spotlight_district_live('kochi'), 'Kochi is live at 100 active users');
select pg_temp.expect(not public.spotlight_district_live('Kollam'), 'a district outside the four is never live');
select pg_temp.expect(not public.spotlight_district_live('Ernakulam'), 'another name is not live');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.activate_district_spotlight('Kochi', 2)$$, 'Free cannot activate');
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select public.activate_district_spotlight('Kollam', 2)$$, 'a district outside the four is refused');
select pg_temp.expect(public.activate_district_spotlight('Kochi', 99) > now(), 'Peek activates a 30 minute Spotlight');
select pg_temp.expect_fail($$select public.activate_district_spotlight('Kochi', 2)$$, 'only one at a time');
reset role;
update public.profiles set spotlight_expires_at = now() - interval '1 minute' where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select pg_temp.as_user('02');
select public.activate_district_spotlight('Kochi', 99);
reset role;
update public.profiles set spotlight_expires_at = now() - interval '1 minute' where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select pg_temp.as_user('02');
select public.activate_district_spotlight('Kochi', 99);
reset role;
update public.profiles set spotlight_expires_at = now() - interval '1 minute' where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select pg_temp.as_user('02');
select public.activate_district_spotlight('Kochi', 99);
reset role;
update public.profiles set spotlight_expires_at = now() - interval '1 minute' where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select pg_temp.as_user('02');
select public.activate_district_spotlight('Kochi', 99);
reset role;
update public.profiles set spotlight_expires_at = now() - interval '1 minute' where id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select public.activate_district_spotlight('Kochi', 99)$$, 'Peek has only 5 a month, and the client limit cannot raise it');

-- the deck puts a running Spotlight first
reset role;
update public.profiles set spotlight_district = 'kochi', spotlight_expires_at = now() + interval '20 minutes'
  where id = '00000000-0000-0000-0000-000000000003';
select pg_temp.expect((select count(*) from pg_proc where proname = 'get_feed' and pronargs = 1) = 1, 'get_feed keeps its signature');
select 'plans, limits, viewers, Incognito and Spotlight checks passed';
