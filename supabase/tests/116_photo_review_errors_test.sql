\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,4) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000004', 'moderator');
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal2')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

-- user 01 already has 6 photos, user 02 has 2; each has one pending upload.
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('90000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'f1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'f2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'f3', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'f4', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'f5', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('90000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'f6', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
update public.profiles set photo_urls = array['90000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005', '90000000-0000-0000-0000-000000000006']::text[] where id = '00000000-0000-0000-0000-000000000001';
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('a0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'photo', 'approved', 'g1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('a0000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'photo', 'approved', 'g2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
update public.profiles set photo_urls = array['a0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000002'] where id = '00000000-0000-0000-0000-000000000002';
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes) values
  ('50000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'photo', 'pending', 'p1', 'k', 'kek', 'n', 's', 10, 10, 10),
  ('50000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'photo', 'pending', 'p2', 'k', 'kek', 'n', 's', 10, 10, 10);

set role authenticated;
select pg_temp.as_user('04');
select pg_temp.expect((select count(*) from public.mod_pending_media_v2()) = 2, 'the v2 list shows both');
select pg_temp.expect((select owner_photos from public.mod_pending_media_v2() where id = '50000000-0000-0000-0000-000000000001') = 6, 'it says the owner has 6 photos');
select pg_temp.expect_fail($$select public.mod_review_media('50000000-0000-0000-0000-000000000001', true)$$, 'approving a photo for a full profile is refused');
reset role;
select pg_temp.expect((select status from public.media_objects where id = '50000000-0000-0000-0000-000000000001') = 'pending', 'the refused photo stays pending');
set role authenticated;
select pg_temp.as_user('04');
select public.mod_review_media('50000000-0000-0000-0000-000000000002', true);
reset role;
select pg_temp.expect((select status from public.media_objects where id = '50000000-0000-0000-0000-000000000002') = 'approved', 'a photo with room is approved');
set role authenticated;
select pg_temp.as_user('04');
reset role;
select pg_temp.expect((select cardinality(photo_urls) from public.profiles where id = '00000000-0000-0000-0000-000000000002') = 3, 'and attached to the profile');
set role authenticated;
select pg_temp.as_user('04');
select public.mod_review_media('50000000-0000-0000-0000-000000000001', false);
reset role;
select pg_temp.expect((select status from public.media_objects where id = '50000000-0000-0000-0000-000000000001') = 'rejected', 'the full-profile photo can be rejected');
set role authenticated;
select pg_temp.as_user('04');
select pg_temp.expect_fail($$select public.mod_review_media('50000000-0000-0000-0000-000000000001', false)$$, 'a decided photo is not pending any more');
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select * from public.mod_pending_media_v2()$$, 'a normal user cannot list pending photos');
reset role;
