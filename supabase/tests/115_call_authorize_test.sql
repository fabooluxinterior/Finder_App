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

-- the call itself
reset role;
update public.user_restrictions set lifted_at = now();
set role authenticated;
select pg_temp.as_user('01');
create temp table t_call as select public.call_start('00000000-0000-0000-0000-000000000002') as id;
grant select on t_call to authenticated;
reset role;
select pg_temp.expect((select count(*) from public.user_notifications where user_id = '00000000-0000-0000-0000-000000000002' and kind = 'call') = 1, 'the callee is notified');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.call_start('00000000-0000-0000-0000-000000000002')$$, 'a second call while one is ringing is refused');
select pg_temp.expect((select state from public.call_get((select id from t_call))) = 'ringing', 'caller sees ringing');
select pg_temp.expect_fail($$select public.call_respond((select id from t_call), true)$$, 'the caller cannot answer their own call');
select pg_temp.as_user('05');
select pg_temp.expect((select count(*) from public.call_get((select id from t_call))) = 0, 'a stranger cannot see the call');
select pg_temp.expect((select count(*) from public.voice_calls) = 0, 'a stranger cannot read call rows');
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.call_incoming()) = 1, 'the callee sees the ringing call');
select pg_temp.expect(public.call_respond((select id from t_call), true) = 'accepted', 'the callee accepts');
select pg_temp.expect((select state from public.call_get((select id from t_call))) = 'accepted', 'state is accepted');
select pg_temp.expect((select count(*) from public.call_incoming()) = 0, 'no longer ringing');
select pg_temp.expect(public.call_end((select id from t_call)) = 'ended', 'either side can hang up');
select pg_temp.expect(public.call_end((select id from t_call)) = 'ended', 'ending twice is harmless');
select pg_temp.as_user('01');
create temp table t_call2 as select public.call_start('00000000-0000-0000-0000-000000000002') as id;
grant select on t_call2 to authenticated;
select pg_temp.expect(public.call_end((select id from t_call2)) = 'cancelled', 'the caller cancels a ringing call');
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.call_incoming()) = 0, 'a cancelled call stops ringing');
-- decline, and a stale ringing call counts as missed
select pg_temp.as_user('01');
create temp table t_call3 as select public.call_start('00000000-0000-0000-0000-000000000002') as id;
grant select on t_call3 to authenticated;
select pg_temp.as_user('02');
select pg_temp.expect(public.call_respond((select id from t_call3), false) = 'declined', 'the callee declines');
reset role;
update public.voice_calls set state = 'ringing', ended_at = null, created_at = now() - interval '2 minutes' where id = (select id from t_call3);
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.call_incoming()) = 0, 'an unanswered call older than 60 seconds is not offered');
select pg_temp.expect(public.call_respond((select id from t_call3), true) = 'missed', 'answering too late is a missed call');
-- blocked mid-call: accepting is refused
select pg_temp.as_user('01');
create temp table t_call4 as select public.call_start('00000000-0000-0000-0000-000000000002') as id;
grant select on t_call4 to authenticated;
reset role;
insert into public.blocks (blocker_id, blocked_id) values ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002');
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.call_incoming()) = 0, 'a blocked caller does not ring');
select pg_temp.expect_fail($$select public.call_respond((select id from t_call4), true)$$, 'accepting after a block is refused');
-- direct writes are impossible
select pg_temp.expect_fail($$update public.voice_calls set state = 'accepted'$$, 'no direct update');
select pg_temp.expect_fail($$insert into public.voice_calls (caller_id, callee_id) values ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000005')$$, 'no direct insert');
reset role;
delete from public.blocks;

-- anonymous callers cannot use it
reset role;
set role anon;
select pg_temp.expect_fail($$select public.call_authorize('00000000-0000-0000-0000-000000000002')$$, 'anon cannot call it');
reset role;
