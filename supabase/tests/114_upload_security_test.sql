\set ON_ERROR_STOP 1
-- 01 and 02 are users; 03 moderator; 04 admin.
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,4) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000003', 'moderator'), ('00000000-0000-0000-0000-000000000004', 'admin');
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text, aal text default 'aal1') returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', aal)::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

-- the quarantine bucket: private, 5 MB, JPEG and PNG only
select pg_temp.expect((select not public and file_size_limit = 5242880 and allowed_mime_types = array['image/jpeg','image/png','image/webp']
                         from storage.buckets where id = 'uploads_quarantine'), 'quarantine bucket is private, 5 MB, images only');
-- nobody can read the quarantine through a policy (insert-only for the owner)
select pg_temp.expect(not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
                                    and qual ilike '%uploads_quarantine%' and cmd in ('SELECT', 'ALL')),
                      'no policy reads the quarantine bucket');

-- the audit log is service-only
select public.service_log_upload('00000000-0000-0000-0000-000000000001', 'photo', 'rejected', 'explicit_content', 'clean', '{"sexual":"0.900"}', 1000, 300, 300, 'abc');
select public.service_log_upload('00000000-0000-0000-0000-000000000001', 'photo', 'malware', 'security_threat', 'infected', '{}', 1000, null, null, 'def');
select public.service_log_upload('00000000-0000-0000-0000-000000000002', 'photo', 'approved', null, 'clean', '{}', 1000, 300, 300, 'ghi');
select pg_temp.expect((select public.service_recent_upload_blocks('00000000-0000-0000-0000-000000000001', 60)) = 9, 'a malware hit weighs more than a plain rejection');
select pg_temp.expect((select public.service_recent_upload_blocks('00000000-0000-0000-0000-000000000002', 60)) = 0, 'approved uploads are not blocks');

set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select * from public.upload_audit_log$$, 'users cannot read the audit table');
select pg_temp.expect_fail($$select * from public.mod_upload_audit()$$, 'users cannot read the staff history');
select pg_temp.expect_fail($$select public.service_log_upload('00000000-0000-0000-0000-000000000001','photo','approved',null,'clean','{}',1,1,1,'x')$$, 'users cannot write the audit log');
select pg_temp.expect_fail($$select public.service_recent_upload_blocks('00000000-0000-0000-0000-000000000001', 60)$$, 'users cannot read block counts');
reset role;
set role anon;
select pg_temp.expect_fail($$select * from public.mod_upload_stats()$$, 'anonymous cannot read stats');
reset role;

set role authenticated;
select pg_temp.as_user('03', 'aal2');
select pg_temp.expect((select count(*) from public.mod_upload_audit('malware')) = 1, 'a moderator sees the malware alert');
select pg_temp.expect((select count(*) from public.mod_upload_audit()) = 3, 'a moderator sees the history');
select pg_temp.expect((select last_24h from public.mod_upload_stats() where outcome = 'rejected') = 1, 'stats count rejected');
reset role;
select pg_temp.expect(exists (select 1 from public.access_audit_log where action = 'view_upload_audit'), 'staff views are audited');

-- approval needs a clean scan
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation) values
  ('30000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'gallery', 'pending', 'a', 'k', 'kek', 'n', 's', 10, 10, 10, '{"scan":"unavailable","intended":"approved"}'),
  ('30000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'gallery', 'pending', 'b', 'k', 'kek', 'n', 's', 10, 10, 10, '{"scan":"clean"}'),
  ('30000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', 'gallery', 'pending', 'c', 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'),
  ('30000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000001', 'gallery', 'pending', 'd', 'k', 'kek', 'n', 's', 10, 10, 10, '{"scan":"unavailable"}');
set role authenticated;
select pg_temp.as_user('03', 'aal2');
select pg_temp.expect_fail($$select public.mod_review_media('30000000-0000-0000-0000-000000000001', true)$$, 'a moderator cannot approve an unscanned photo');
select public.mod_review_media('30000000-0000-0000-0000-000000000002', true);
select public.mod_review_media('30000000-0000-0000-0000-000000000003', true);
select public.mod_review_media('30000000-0000-0000-0000-000000000001', false);
reset role;
select pg_temp.expect((select status from public.media_objects where id = '30000000-0000-0000-0000-000000000002') = 'approved', 'a clean photo can be approved');
select pg_temp.expect((select status from public.media_objects where id = '30000000-0000-0000-0000-000000000003') = 'approved', 'a photo from before the scan existed can still be approved');
select pg_temp.expect((select status from public.media_objects where id = '30000000-0000-0000-0000-000000000001') = 'rejected', 'an unscanned photo can still be rejected');

-- held photos are listed, then released or rejected by the scanner
select pg_temp.expect((select count(*) from public.service_held_media()) = 1, 'one photo is still held');
select pg_temp.expect(coalesce(cardinality(public.service_release_held('30000000-0000-0000-0000-000000000004', false)), 0) = 0, 'infected release returns nothing');
select pg_temp.expect((select status from public.media_objects where id = '30000000-0000-0000-0000-000000000004') = 'rejected', 'infected held photo is rejected');
select pg_temp.expect((select moderation ->> 'scan' from public.media_objects where id = '30000000-0000-0000-0000-000000000004') = 'infected', 'scan result is recorded');
set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select public.service_release_held('30000000-0000-0000-0000-000000000004', true)$$, 'users cannot release held photos');
reset role;
