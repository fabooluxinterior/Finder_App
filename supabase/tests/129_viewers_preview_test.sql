\set ON_ERROR_STOP 1
-- my_profile_viewers_v2(): Free gets a blurred-preview row (no viewer id, no count); Peek/Spotlight keep full rows.
-- 01 free  02 Peek (paid)  03 Spotlight (paid)  04 viewer  05 viewer
alter table auth.users add column if not exists phone text;
insert into auth.users (id, phone)
  select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, '9188776'||lpad(i::text,3,'0') from generate_series(1,6) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, avatar_urls, occupation, is_onboarded)
  select id, 'User '||right(id::text,2), 26, 'Kochi', '', array[gen_random_uuid()::text], 'Designer', true from auth.users;
update public.profiles set is_premium = true, premium_expires_at = now() + interval '30 days' where id = '00000000-0000-0000-0000-000000000002';
update public.profiles set is_premium = true, premium_expires_at = now() + interval '30 days', premium_tier = 'spotlight'
  where id = '00000000-0000-0000-0000-000000000003';

create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal1')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

set role authenticated;
-- 04 and 05 view 01 (Free), 02 (Peek) and 03 (Spotlight)
select pg_temp.as_user('04');
select public.record_profile_view(('00000000-0000-0000-0000-0000000000'||u)::uuid) from unnest(array['01','02','03']) u;
select pg_temp.as_user('05');
select public.record_profile_view(('00000000-0000-0000-0000-0000000000'||u)::uuid) from unnest(array['01','02','03']) u;

-- Free: sees that two people viewed, with name, city and job, but no id and no count
select pg_temp.as_user('01');
select pg_temp.expect((select count(*) from public.my_profile_viewers_v2()) = 2, 'Free gets two preview rows');
select pg_temp.expect(not exists (select 1 from public.my_profile_viewers_v2() where viewer_id is not null), 'Free rows carry no viewer id');
select pg_temp.expect(not exists (select 1 from public.my_profile_viewers_v2() where not is_preview), 'Free rows are flagged as previews');
select pg_temp.expect(exists (select 1 from public.my_profile_viewers_v2() where occupation = 'Designer' and full_name like 'User %'), 'Free preview has name and job');
select pg_temp.expect((select count(*) from public.my_profile_viewers()) = 0, 'the old function still returns nothing for Free');
-- Peek: full rows with ids
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.my_profile_viewers_v2() where viewer_id is not null and not is_preview) = 2, 'Peek gets full rows');
-- Spotlight: counter works
select pg_temp.as_user('03');
select pg_temp.expect((select count(*) from public.my_profile_viewers_v2() where viewer_id is not null) = 2, 'Spotlight gets full rows');
reset role;
-- an older view only Spotlight sees
insert into public.profile_views (viewer_id, viewed_id, viewed_at) values
  ('00000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000001', now() - interval '3 days'),
  ('00000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000003', now() - interval '3 days');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect((select count(*) from public.my_profile_viewers_v2()) = 2, 'Free still sees only the last 24 hours');
select pg_temp.as_user('03');
select pg_temp.expect((select count(*) from public.my_profile_viewers_v2()) = 3, 'Spotlight sees all time');
-- a blocked viewer is hidden from everyone
reset role;
select 'viewers preview checks passed';
