\set ON_ERROR_STOP 1
-- 01 and 02 are users; 03 admin.
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,3) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000003', 'admin');
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text, aal text default 'aal1') returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', aal)::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

-- media rows for the photos (as the upload pipeline would create them)
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes)
select ('10000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, ('00000000-0000-0000-0000-0000000000'||lpad((1 + (i-1)/3)::text,2,'0'))::uuid,
       'selfie', 'pending', 'p'||i, 'k', 'kek', 'n', 's', 10, 10, 10 from generate_series(1,6) i;
insert into public.verification_requests (id, user_id, pose) values
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'x'),
  ('20000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'x');

-- defaults: selfies are manual, profile photos automatic
select pg_temp.expect(not (select auto_approve from public.verification_settings where id = true), 'selfies are reviewed by staff by default');
select pg_temp.expect((select profile_photos_auto from public.verification_settings where id = true), 'profile photos are approved automatically by default');
select pg_temp.expect((select public.profile_photos_auto_approve()), 'upload function reads automatic');
-- automatic selfie approval switched on with no spot check
update public.verification_settings set auto_approve = true, spot_check_percent = 0 where id = true;
select pg_temp.expect(public.attach_verification_photo('00000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'front', true) = 'waiting', 'first photo: waiting');
select pg_temp.expect(public.attach_verification_photo('00000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'left', true) = 'waiting', 'second photo: waiting');
select pg_temp.expect((select not is_verified from public.profiles where id = '00000000-0000-0000-0000-000000000001'), 'not verified before the third photo');
select pg_temp.expect(public.attach_verification_photo('00000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003', 'right', true) = 'approved', 'third photo with a good pose check: approved at once');
select pg_temp.expect((select is_verified from public.profiles where id = '00000000-0000-0000-0000-000000000001'), 'the badge is given');
select pg_temp.expect((select status = 'approved' and decision = 'auto' from public.verification_requests where id = '20000000-0000-0000-0000-000000000001'), 'recorded as an automatic decision');
select pg_temp.expect((select count(*) = 1 from public.user_notifications where user_id = '00000000-0000-0000-0000-000000000001' and kind = 'verification'), 'the verified notification is sent');
select pg_temp.expect((select count(*) = 1 from public.access_audit_log where action = 'auto_approve_verification'), 'the decision is audited');
select pg_temp.expect_fail($$select public.attach_verification_photo('00000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003', 'front', true)$$, 'a finished request takes no more photos');

-- pose check failed on the phone: goes to staff
select public.attach_verification_photo('00000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000004', 'front', true);
select public.attach_verification_photo('00000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000005', 'left', false);
select pg_temp.expect(public.attach_verification_photo('00000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000006', 'right', true) = 'manual', 'a failed pose check goes to a person');
select pg_temp.expect((select status = 'pending' and decision = 'manual' and not pose_ok from public.verification_requests where id = '20000000-0000-0000-0000-000000000002'), 'pending, manual');
select pg_temp.expect((select not is_verified from public.profiles where id = '00000000-0000-0000-0000-000000000002'), 'no badge yet');

-- settings and staff queue
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select * from public.mod_verification_queue_v2()$$, 'users cannot see the queue');
select pg_temp.expect_fail($$select public.attach_verification_photo('00000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003', 'front', true)$$, 'users cannot call the attach function');
select pg_temp.expect_fail($$select * from public.verification_settings$$, 'settings are not readable directly');
select pg_temp.as_user('03', 'aal2');
select pg_temp.expect((select count(*) = 1 from public.mod_verification_queue_v2() where left_media is not null and right_media is not null), 'staff see the pending request with three photos');
select pg_temp.expect((select spot_check_percent = 0 from public.verification_settings_get()), 'settings readable by staff');
select public.admin_set_verification_settings(false, 40, false);
select pg_temp.expect((select not auto_approve and spot_check_percent = 40 and not profile_photos_auto from public.verification_settings_get()), 'admin sets selfie review, the spot check and profile photo review');
select pg_temp.expect_fail($$select public.admin_set_verification_settings(true, 150, true)$$, 'percent is validated');
select public.admin_set_verification_settings(false, 25, true);
select pg_temp.expect((select profile_photos_auto from public.verification_settings_get()), 'profile photos can be switched back to automatic');
