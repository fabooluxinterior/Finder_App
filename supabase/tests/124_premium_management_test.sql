\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,5) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000001', 'admin'), ('00000000-0000-0000-0000-000000000005', 'moderator');
-- user 04 has a PAID plan
update public.profiles set is_premium = true, premium_expires_at = now() + interval '40 days' where id = '00000000-0000-0000-0000-000000000004';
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
select pg_temp.as_user('03');
select pg_temp.expect_fail($$select public.admin_grant_premium(array['00000000-0000-0000-0000-000000000002']::uuid[], '6m')$$, 'an ordinary user cannot grant Premium');
select pg_temp.as_user('05');
select pg_temp.expect_fail($$select public.admin_grant_premium(array['00000000-0000-0000-0000-000000000002']::uuid[], '6m')$$, 'a moderator cannot grant Premium');
select pg_temp.expect_fail($$select * from public.comp_premium$$, 'the grant table cannot be read directly');
select pg_temp.expect_fail($$insert into public.comp_premium (user_id, duration, expires_at) values ('00000000-0000-0000-0000-000000000003', '3m', now())$$, 'a user cannot write their own grant');

select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.admin_grant_premium(array['00000000-0000-0000-0000-000000000002']::uuid[], '5y')$$, 'an unknown duration is refused');
select pg_temp.expect_fail($$select public.admin_grant_premium('{}'::uuid[], '3m')$$, 'an empty selection is refused');
select pg_temp.expect((public.admin_grant_premium(array['00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000004']::uuid[], '6m') ->> 'granted')::int = 2, 'admin grants 6 months to two people');
select pg_temp.expect((public.admin_grant_premium(array['00000000-0000-0000-0000-000000000002']::uuid[], '3m') -> 'skipped' -> 0 ->> 'reason') = 'already_active', 'a duplicate grant is skipped');
select pg_temp.expect((public.admin_grant_premium(array['00000000-0000-0000-0000-000000000003']::uuid[], 'life') ->> 'granted')::int = 1, 'admin grants lifetime');
reset role;
select pg_temp.expect((select expires_at from public.comp_premium where user_id = '00000000-0000-0000-0000-000000000003') is null, 'lifetime never expires');
select pg_temp.expect((select expires_at between now() + interval '5 months 28 days' and now() + interval '6 months 2 days' from public.comp_premium where user_id = '00000000-0000-0000-0000-000000000002'), 'six months ends six calendar months from now (server computed)');
select pg_temp.expect((select count(*) from public.comp_premium_events where event = 'granted') = 3, 'three grants are in the history');

-- privacy: only the owner sees it
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect(public.is_premium('00000000-0000-0000-0000-000000000002'), 'the owner has Premium for their own checks');
select pg_temp.expect(public.has_fast_track('00000000-0000-0000-0000-000000000002'), 'and Fast-Track');
select pg_temp.expect((select plan from public.my_access_status()) = 'fast_track', 'the app sees the Fast-Track plan');
select pg_temp.expect((select count(*) from public.my_premium()) = 1 and (select active from public.my_premium()), 'the owner reads the card data');
select pg_temp.as_user('03');
select pg_temp.expect(not public.is_premium('00000000-0000-0000-0000-000000000002'), 'another user cannot see that person has Premium');
select pg_temp.expect(public.is_premium('00000000-0000-0000-0000-000000000003'), 'lifetime owner has Premium');
select pg_temp.expect((select count(*) from public.my_premium() where lifetime) = 1, 'lifetime owner sees a lifetime card');
select pg_temp.as_user('02');
select pg_temp.expect(not public.is_premium('00000000-0000-0000-0000-000000000003'), 'and cannot see the lifetime person either');
select pg_temp.expect_fail($$select public.admin_premium_list()$$, 'the member list is admin only');
select pg_temp.expect_fail($$select public.admin_premium_history()$$, 'the history is admin only');

-- paid plan protection and revoke
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.admin_revoke_premium('00000000-0000-0000-0000-000000000002', '')$$, 'revoke needs a reason');
select pg_temp.expect_fail($$select public.admin_revoke_premium('00000000-0000-0000-0000-000000000003', 'ok')$$, 'a reason shorter than 3 characters is refused');
select public.admin_revoke_premium('00000000-0000-0000-0000-000000000004', 'Testing the paid plan stays');
select public.admin_revoke_premium('00000000-0000-0000-0000-000000000002', 'Testing revoke');
select pg_temp.expect_fail($$select public.admin_revoke_premium('00000000-0000-0000-0000-000000000002', 'again')$$, 'a revoked grant cannot be revoked twice');
select pg_temp.as_user('02');
select pg_temp.expect(not public.is_premium('00000000-0000-0000-0000-000000000002'), 'revoking switches the access off at once');
select pg_temp.expect((select count(*) from public.my_premium()) = 0, 'and the card disappears');
select pg_temp.as_user('04');
select pg_temp.expect(public.is_premium('00000000-0000-0000-0000-000000000004'), 'revoking the gift keeps the paid plan working');
reset role;
select pg_temp.expect((select is_premium and premium_expires_at > now() + interval '39 days' from public.profiles where id = '00000000-0000-0000-0000-000000000004'), 'the paid plan record is untouched');
select pg_temp.expect((select revoke_reason from public.comp_premium where user_id = '00000000-0000-0000-0000-000000000002') = 'Testing revoke' and (select revoked_by from public.comp_premium where user_id = '00000000-0000-0000-0000-000000000002') = '00000000-0000-0000-0000-000000000001', 'the reason and the admin are recorded');
select pg_temp.expect((select count(*) from public.comp_premium_events where event = 'revoked') = 2, 'both revocations are in the history');
select pg_temp.expect((select count(*) from public.access_audit_log where action in ('premium_granted','premium_revoked')) = 5, 'grants and revocations are in the audit log');

-- expiry by time, with no cron needed
update public.comp_premium set duration = '3m', expires_at = now() - interval '1 minute' where user_id = '00000000-0000-0000-0000-000000000003';
set role authenticated;
select pg_temp.as_user('03');
select pg_temp.expect(not public.is_premium('00000000-0000-0000-0000-000000000003'), 'an expired grant stops working even before the clean-up runs');
select pg_temp.expect((select count(*) from public.my_premium()) = 0, 'and its card disappears');
reset role;
select pg_temp.expect(public.expire_comp_premium() = 1, 'the clean-up marks it expired');
select pg_temp.expect((select status from public.comp_premium where user_id = '00000000-0000-0000-0000-000000000003') = 'expired', 'status is expired');
select pg_temp.expect((select count(*) from public.comp_premium_events where event = 'expired') = 1, 'expiry is in the history');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect((public.admin_grant_premium(array['00000000-0000-0000-0000-000000000003']::uuid[], '1y') ->> 'granted')::int = 1, 'an expired person can be granted again');
select pg_temp.expect((public.admin_grant_premium(array['00000000-0000-0000-0000-000000000002']::uuid[], '3m') ->> 'granted')::int = 1, 'a revoked person can be granted again');
select pg_temp.expect((select (public.admin_premium_overview() ->> 'active')::int) = 2, 'overview counts two active');
select pg_temp.expect((select count(*) from public.admin_premium_list('user 0', 'active', 'name', 0, 25)) = 2, 'the list filters and searches');
select pg_temp.expect((select max(total) from public.admin_premium_list(null, 'all', 'expiry', 0, 1)) >= 3, 'the list reports the total for paging');
select pg_temp.expect((select count(*) from public.admin_premium_candidates('user')) >= 4, 'the grant dialog can search people');
select pg_temp.expect((select count(*) from public.admin_premium_history('00000000-0000-0000-0000-000000000002')) >= 3, 'one person history is available');
reset role;
select 'ok: premium management suite finished';
