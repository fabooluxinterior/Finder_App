\set ON_ERROR_STOP 1
-- 01 deletes their account. 02 and 03 were connected to 01 (02 blocked 01? no: 03 blocked 01). 04 is a stranger. 05 was never accepted.
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,6) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.swipes_and_requests (sender_id, receiver_id, action) values
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'follow_requested'),
  ('00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', 'follow_requested'),
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000005', 'follow_requested');
update public.swipes_and_requests set action = 'accepted', responded_at = now() where receiver_id in ('00000000-0000-0000-0000-000000000002') or sender_id = '00000000-0000-0000-0000-000000000003';
-- 06 is accepted with 01 too but blocked them: no row for 06.
insert into public.swipes_and_requests (sender_id, receiver_id, action) values ('00000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000001', 'follow_requested');
update public.swipes_and_requests set action = 'accepted', responded_at = now() where sender_id = '00000000-0000-0000-0000-000000000006';
-- 06 then blocks 01
insert into public.blocks (blocker_id, blocked_id) values ('00000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000001');

create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text, aal text default 'aal1') returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', aal)::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

-- 01 prepares to delete the account
set role authenticated;
select pg_temp.as_user('01');
select count(*) from public.prepare_account_deletion();
reset role;
select pg_temp.expect((select count(*) from public.deleted_peers) = 2, 'a row for each connected person (02 and 03)');
select pg_temp.expect(exists(select 1 from public.deleted_peers where owner_id = '00000000-0000-0000-0000-000000000002' and peer_id = '00000000-0000-0000-0000-000000000001'), '02 is told 01 is gone');
select pg_temp.expect(exists(select 1 from public.deleted_peers where owner_id = '00000000-0000-0000-0000-000000000003' and peer_id = '00000000-0000-0000-0000-000000000001'), '03 is told too (03 was the one who asked)');
select pg_temp.expect(not exists(select 1 from public.deleted_peers where owner_id = '00000000-0000-0000-0000-000000000006'), 'not when the other person blocked the account');
select pg_temp.expect(not exists(select 1 from public.deleted_peers where owner_id in ('00000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000005')), 'not for strangers or a request that was never accepted');

-- calling it again does not duplicate
set role authenticated;
select pg_temp.as_user('01');
select count(*) from public.prepare_account_deletion();
reset role;
select pg_temp.expect((select count(*) from public.deleted_peers) = 2, 'calling it twice adds nothing');

-- the account really goes (what the delete-account function does next); the survivors keep their row
delete from auth.users where id = '00000000-0000-0000-0000-000000000001';
select pg_temp.expect((select count(*) from public.deleted_peers) = 2, 'the rows outlive the deleted account');
select pg_temp.expect(not exists(select 1 from public.profiles where id = '00000000-0000-0000-0000-000000000001'), 'the profile is gone');

-- who can read and change it
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.deleted_peers) = 1, '02 sees only their own row');
select pg_temp.expect_fail($$insert into public.deleted_peers (owner_id, peer_id) values ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000004')$$, 'the app cannot add rows');
select pg_temp.expect_fail($$update public.deleted_peers set peer_id = '00000000-0000-0000-0000-000000000004'$$, 'the app cannot change rows');
select pg_temp.as_user('04');
select pg_temp.expect((select count(*) from public.deleted_peers) = 0, 'a stranger sees nothing');
select pg_temp.as_user('02');
delete from public.deleted_peers;
select pg_temp.expect((select count(*) from public.deleted_peers) = 0, '02 can remove their own row (and only theirs)');
reset role;
select pg_temp.expect((select count(*) from public.deleted_peers) = 1, 'the other survivor keeps theirs');

-- anonymous reasons: nobody but the service role can read or write
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect_fail($$insert into public.account_deletion_reasons (reason) values ('found_match')$$, 'the app cannot write reasons');
select pg_temp.expect_fail($$select * from public.account_deletion_reasons$$, 'the app cannot read reasons');
reset role;
insert into public.account_deletion_reasons (reason, details) values ('found_match', 'met someone');
select pg_temp.expect_fail($$insert into public.account_deletion_reasons (reason) values ('because')$$, 'only the known reasons are accepted');
select pg_temp.expect_fail($$insert into public.account_deletion_reasons (reason, details) values ('other', repeat('x', 301))$$, 'details are limited to 300 characters');
select pg_temp.expect((select count(*) from information_schema.columns where table_name = 'account_deletion_reasons' and column_name like '%user%') = 0, 'no user id is stored with a reason');
