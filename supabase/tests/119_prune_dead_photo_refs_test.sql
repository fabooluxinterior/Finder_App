\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,3) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;

alter table public.media_objects disable trigger media_auto_approve;
-- user 01: six photos, all deleted afterwards but still listed (the bug). user 02: two live photos and one dead.
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('c0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'photo', 'deleted', 'd1', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('c0000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'photo', 'deleted', 'd2', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('c0000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000002', 'photo', 'approved', 'd3', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('c0000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000002', 'photo', 'approved', 'd4', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('c0000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000002', 'photo', 'rejected', 'd5', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
update public.profiles set photo_urls = array['c0000000-0000-0000-0000-000000000001','c0000000-0000-0000-0000-000000000002','x3','x4','x5','x6'] where id = '00000000-0000-0000-0000-000000000001';
update public.profiles set photo_urls = array['c0000000-0000-0000-0000-000000000003','c0000000-0000-0000-0000-000000000005','c0000000-0000-0000-0000-000000000004'] where id = '00000000-0000-0000-0000-000000000002';
alter table public.media_objects enable trigger media_auto_approve;

select pg_temp.expect(public.prune_dead_photo_refs(null) = 2, 'two profiles had dead references');
select pg_temp.expect((select cardinality(photo_urls) from public.profiles where id = '00000000-0000-0000-0000-000000000001') = 0, 'the all-dead profile is empty');
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000002') = array['c0000000-0000-0000-0000-000000000003','c0000000-0000-0000-0000-000000000004'], 'live photos stay, in order');
select pg_temp.expect((select count(*) from public.media_objects) = 5, 'no photo row was deleted');
select pg_temp.expect(public.prune_dead_photo_refs(null) = 0, 'running it again changes nothing');

-- a new upload now has room (it used to be blocked by the dead entries) and is approved at once
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('c0000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000001', 'photo', 'pending', 'd6', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}');
select pg_temp.expect((select status from public.media_objects where id = 'c0000000-0000-0000-0000-000000000006') = 'approved', 'a new photo is approved');
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000001') = array['c0000000-0000-0000-0000-000000000006'], 'and is the only photo listed');

-- a photo that becomes deleted or rejected leaves the list at once
update public.media_objects set status = 'deleted' where id = 'c0000000-0000-0000-0000-000000000006';
select pg_temp.expect((select cardinality(photo_urls) from public.profiles where id = '00000000-0000-0000-0000-000000000001') = 0, 'deleting a photo removes it from the profile');
update public.media_objects set status = 'rejected' where id = 'c0000000-0000-0000-0000-000000000004';
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000002') = array['c0000000-0000-0000-0000-000000000003'], 'rejecting a photo removes it too');
select pg_temp.expect((select photo_urls from public.profiles where id = '00000000-0000-0000-0000-000000000003') = '{}', 'other profiles are untouched');
