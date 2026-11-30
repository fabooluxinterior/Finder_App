\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,5) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000004', 'admin');
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal2')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('90000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f3', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f4', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f5', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f6', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
update public.profiles set photo_urls = array['90000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005', '90000000-0000-0000-0000-000000000006']::text[] where id = '00000000-0000-0000-0000-000000000003';
insert into public.user_restrictions (user_id, kind, reason) values ('00000000-0000-0000-0000-000000000005', 'suspended', 'test');
alter table public.media_objects disable trigger media_auto_approve; -- this suite tests the job on its own
-- 1 clean (provider none), 2 flagged by a provider, 3 selfie, 4 owner has 6 photos, 5 suspended owner, 6 too new
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation, created_at) values
  ('60000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'photo',  'pending', 'p1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}', now() - interval '1 minute'),
  ('60000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'photo',  'pending', 'p2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"openai","sexual":0.6}', now() - interval '1 minute'),
  ('60000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000002', 'selfie', 'pending', 'p3', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}', now() - interval '1 minute'),
  ('60000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000003', 'photo',  'pending', 'p4', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}', now() - interval '1 minute'),
  ('60000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000005', 'photo',  'pending', 'p5', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}', now() - interval '1 minute'),
  ('60000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000002', 'photo',  'pending', 'p6', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}', now());

alter table public.media_objects enable trigger media_auto_approve;
select pg_temp.expect(public.photo_auto_approve_enabled(), 'automatic approval is on by default');
select pg_temp.expect(public.service_auto_approve_photos() = 1, 'exactly one photo is approved');
select pg_temp.expect((select status from public.media_objects where id = '60000000-0000-0000-0000-000000000001') = 'approved', 'the clean photo is approved');
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000001') = array['60000000-0000-0000-0000-000000000001'], 'and attached to the profile');
select pg_temp.expect((select status from public.media_objects where id = '60000000-0000-0000-0000-000000000002') = 'pending', 'a photo a safety check flagged stays for a person');
select pg_temp.expect((select status from public.media_objects where id = '60000000-0000-0000-0000-000000000003') = 'pending', 'selfies are never auto approved');
select pg_temp.expect((select status from public.media_objects where id = '60000000-0000-0000-0000-000000000004') = 'pending', 'a full profile is left pending');
select pg_temp.expect((select status from public.media_objects where id = '60000000-0000-0000-0000-000000000005') = 'pending', 'a suspended owner is left pending');
select pg_temp.expect((select status from public.media_objects where id = '60000000-0000-0000-0000-000000000006') = 'pending', 'a photo seconds old is not touched yet');
select pg_temp.expect((select count(*) from public.security_events where kind = 'photo_auto_approved') = 1, 'the approval is logged');
select pg_temp.expect(public.service_auto_approve_photos() = 0, 'running again changes nothing');

-- the switch
set role authenticated;
select pg_temp.as_user('04');
select public.admin_set_photo_auto_approve(false);
select pg_temp.expect(not public.admin_get_photo_auto_approve(), 'admin switches it off');
reset role;
update public.media_objects set created_at = now() - interval '1 minute' where id = '60000000-0000-0000-0000-000000000006';
select pg_temp.expect(public.service_auto_approve_photos() = 0, 'off: nothing is approved');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.admin_set_photo_auto_approve(true)$$, 'a normal user cannot change it');
select pg_temp.expect_fail($$select public.service_auto_approve_photos()$$, 'a normal user cannot run the job');
select pg_temp.as_user('04');
select public.admin_set_photo_auto_approve(true);
reset role;
select pg_temp.expect(public.service_auto_approve_photos() = 1, 'on again: the waiting photo is approved');
