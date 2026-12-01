\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,3) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000001', 'admin'), ('00000000-0000-0000-0000-000000000002', 'moderator');
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal2')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect((select count(*) from public.admin_daily_counts(14)) = 14, 'an admin gets 14 days');
select pg_temp.expect((select sum(new_users) from public.admin_daily_counts(14)) = 3, 'new users are counted');
select pg_temp.expect((select count(*) from public.admin_daily_counts(500)) = 90, 'the range is capped at 90 days');
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.admin_daily_counts(7)) = 7, 'a moderator can read the counts');
select pg_temp.expect((select sum(premium_grants) from public.admin_daily_counts(7)) = 0, 'but Premium grants stay hidden from moderators');
select pg_temp.as_user('03');
select pg_temp.expect_fail($$select * from public.admin_daily_counts(7)$$, 'an ordinary user cannot read the counts');
reset role;
select 'ok: chart counts suite finished';
