\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,4) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;

insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('90000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f3', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f4', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f5', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000003', 'photo', 'approved', 'f6', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
update public.profiles set photo_urls = array['90000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005', '90000000-0000-0000-0000-000000000006']::text[] where id = '00000000-0000-0000-0000-000000000003';
insert into public.profiles (id, full_name, age, city, bio, gender) select '00000000-0000-0000-0000-000000000009', 'x', 25, 'k', '', 'man' where false;

-- a brand-new photo is approved by the trigger the moment it is inserted
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('70000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'photo', 'pending', 'q1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
select pg_temp.expect((select status from public.media_objects where id = '70000000-0000-0000-0000-000000000001') = 'approved', 'a new clean photo is approved at once');
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000001') = array['70000000-0000-0000-0000-000000000001'], 'and shows on the profile');

-- not approved: flagged by a provider, selfie, full profile
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('70000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'photo',  'pending', 'q2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"openai","sexual":0.7}'),
  ('70000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000002', 'selfie', 'pending', 'q3', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('70000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000003', 'photo',  'pending', 'q4', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
select pg_temp.expect((select count(*) from public.media_objects where id in ('70000000-0000-0000-0000-000000000002','70000000-0000-0000-0000-000000000003','70000000-0000-0000-0000-000000000004') and status = 'pending') = 3, 'flagged, selfie and full-profile uploads stay pending');

-- a replacement is left to the job
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation, replaces, created_at) values
  ('70000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000001', 'photo', 'pending', 'q5', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}', '70000000-0000-0000-0000-000000000001', now() - interval '1 minute');
select pg_temp.expect((select status from public.media_objects where id = '70000000-0000-0000-0000-000000000005') = 'pending', 'a replacement waits for the job');
select pg_temp.expect(public.service_auto_approve_photos() = 1, 'the job approves the replacement');
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000001') = array['70000000-0000-0000-0000-000000000005'], 'and swaps it into the same slot');

-- switch off: nothing is approved at upload
update public.photo_review_settings set auto_approve = false;
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('70000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000004', 'photo', 'pending', 'q6', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
select pg_temp.expect((select status from public.media_objects where id = '70000000-0000-0000-0000-000000000006') = 'pending', 'switch off: the upload waits for a person');
update public.photo_review_settings set auto_approve = true;
