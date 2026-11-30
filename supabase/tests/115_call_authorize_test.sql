\set ON_ERROR_STOP 1
-- 01 and 02 connected (long ago); 03 connected to 01 just now; 04 admin; 05 stranger.
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,6) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000004', 'admin');
insert into public.swipes_and_requests (sender_id, receiver_id, action) values
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'follow_requested'),
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'follow_requested');
update public.swipes_and_requests set action = 'accepted', responded_at = now();
update public.swipes_and_requests set responded_at = now() - interval '5 days' where receiver_id = '00000000-0000-0000-0000-000000000002';
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text, aal text default 'aal1') returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', aal)::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect(public.call_token_ok(), 'a normal account can get a call token');
select pg_temp.expect(public.call_authorize('00000000-0000-0000-0000-000000000002'), 'connected and past the waiting time: allowed');
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000003')$$, 'refused before the waiting time');
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000005')$$, 'refused to a stranger');
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000001')$$, 'refused to oneself');
select pg_temp.as_user('02');
select pg_temp.expect(public.call_authorize('00000000-0000-0000-0000-000000000001'), 'works from the other side too');

-- blocked either way
reset role;
insert into public.blocks (blocker_id, blocked_id) values ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000002')$$, 'refused when blocked (blocker side)');
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000001')$$, 'refused when blocked (blocked side)');
reset role;
delete from public.blocks;

-- suspended on either end
insert into public.user_restrictions (user_id, kind, reason) values ('00000000-0000-0000-0000-000000000002', 'suspended', 'test');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000002')$$, 'refused when the other person is suspended');
select pg_temp.as_user('02');
select pg_temp.expect(not public.call_token_ok(), 'a suspended account gets no call token');

-- anonymous callers cannot use it
reset role;
set role anon;
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000002')$$, 'anon cannot call it');
reset role;
