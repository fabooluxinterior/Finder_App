\set ON_ERROR_STOP 1
-- 01, 02 users; 03 moderator.
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,3) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000003', 'moderator');
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text, aal text default 'aal1') returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', aal)::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into public.verification_requests (id, user_id, pose, status, submitted_at) values
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'x', 'pending', now()),
  ('20000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'x', 'pending', now()),
  ('20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000002', 'x', 'pending', now() + interval '1 second');

set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000001', 'verify', null)$$, 'users cannot review');
reset role;
set role authenticated;
select pg_temp.as_user('03', 'aal2');
select pg_temp.expect_fail($$select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000001', 'maybe', 'x')$$, 'unknown decision refused');
select pg_temp.expect_fail($$select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000001', 'decline', null)$$, 'Decline needs a reason');
select pg_temp.expect_fail($$select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000001', 'reverify', '  ')$$, 'Re-verify needs a reason');
select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000001', 'reverify', 'Your face was cut off. Please sit in good light.');
select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000002', 'decline', 'Photos do not match your profile.');
select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000003', 'verify', null);
select pg_temp.expect_fail($$select public.mod_review_verification_v2('20000000-0000-0000-0000-000000000001', 'verify', null)$$, 'a reviewed request cannot be reviewed again');
reset role;

select pg_temp.expect((select status = 'rejected' and decision = 'reverify' and review_reason like 'Your face%' from public.verification_requests where id = '20000000-0000-0000-0000-000000000001'), 're-verify stored with the typed reason');
select pg_temp.expect((select is_verified from public.profiles where id = '00000000-0000-0000-0000-000000000002'), 'verify gives the tick');
select pg_temp.expect(not (select is_verified from public.profiles where id = '00000000-0000-0000-0000-000000000001'), 're-verify gives no tick');
select pg_temp.expect((select title = 'Please verify again' and body like 'Your face%' from public.user_notifications where user_id = '00000000-0000-0000-0000-000000000001' and kind = 'verification_reverify'), 'the person is notified with the reason');
select pg_temp.expect((select count(*) from public.user_notifications where user_id = '00000000-0000-0000-0000-000000000002' and kind = 'verification_declined') = 1, 'decline notifies too');
select pg_temp.expect((select count(*) from public.access_audit_log where action in ('reverify_verification', 'decline_verification', 'verify_verification')) = 3, 'every decision is audited');

set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect((select decision = 'reverify' and reason like 'Your face%' from public.my_verification_notice()), 'the person reads the reason in their verification window');
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.my_verification_notice()) = 0, 'a verified person has no notice');
reset role;
