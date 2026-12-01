\set ON_ERROR_STOP 1
-- 01 and 02 call each other; 03 is a stranger who must never see their calls.
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,4) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.voice_calls (id, caller_id, callee_id, state, created_at, answered_at, ended_at) values
  ('a0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'ended',     now() - interval '5 hours',  now() - interval '5 hours' + interval '5 seconds', now() - interval '5 hours' + interval '4 minutes'),
  ('a0000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'missed',    now() - interval '4 hours',  null, now() - interval '4 hours'),
  ('a0000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'declined',  now() - interval '3 hours',  null, now() - interval '3 hours'),
  ('a0000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'cancelled', now() - interval '2 hours',  null, now() - interval '2 hours'),
  ('a0000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'ringing',   now() - interval '1 hour',   null, null),
  ('a0000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'ringing',   now() - interval '5 seconds', null, null),
  ('a0000000-0000-0000-0000-000000000007', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'accepted',  now() - interval '1 minute', now() - interval '50 seconds', null),
  ('a0000000-0000-0000-0000-000000000008', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'ended',     now() - interval '6 hours',  now() - interval '6 hours', now() - interval '5 hours 50 minutes');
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
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000002')) = 5,
  'finished calls only: ended, missed, declined, cancelled and the stale ringing one (the live ringing and accepted calls are left out)');
select pg_temp.expect((select array_agg(id) from public.chat_calls('00000000-0000-0000-0000-000000000002')) =
  array['a0000000-0000-0000-0000-000000000005','a0000000-0000-0000-0000-000000000004','a0000000-0000-0000-0000-000000000003','a0000000-0000-0000-0000-000000000002','a0000000-0000-0000-0000-000000000001']::uuid[],
  'newest first');
select pg_temp.expect((select state from public.chat_calls('00000000-0000-0000-0000-000000000002') where id = 'a0000000-0000-0000-0000-000000000005') = 'missed',
  'a call left ringing for over a minute is reported as missed');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000002', now() - interval '3 hours 30 minutes')) = 2,
  'p_before pages: only calls older than the cursor');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000002', now(), 2)) = 2, 'p_limit is honoured');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000003')) = 1, 'each pair has its own calls');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000004')) = 0, 'no calls with a person you never called');

-- the other side sees the same calls, caller_id tells who rang
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000001')) = 5, 'the callee sees the same calls');
select pg_temp.expect((select caller_id from public.chat_calls('00000000-0000-0000-0000-000000000001') where id = 'a0000000-0000-0000-0000-000000000002') = '00000000-0000-0000-0000-000000000002',
  'caller_id says who rang');

-- a stranger sees nothing of other people's calls (row-level security still decides)
select pg_temp.as_user('04');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000001')) = 0, 'a stranger gets no rows');
select pg_temp.expect((select count(*) from public.chat_calls('00000000-0000-0000-0000-000000000002')) = 0, 'a stranger gets no rows (other peer)');

-- not callable without signing in
reset role;
set role anon;
select pg_temp.expect_fail($$select * from public.chat_calls('00000000-0000-0000-0000-000000000002')$$, 'anonymous callers cannot use it');
reset role;
select pg_temp.expect((select count(*) from public.voice_calls) = 8, 'no call row was changed');
