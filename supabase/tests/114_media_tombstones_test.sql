\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,2) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, gender) select id, 'User '||right(id::text,2), 25, 'Kochi', '', 'man' from auth.users;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal1')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes) values
  ('40000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'a', 'k', 'kek', 'n', 's', 10, 10, 10),
  ('40000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'b', 'k', 'kek', 'n', 's', 10, 10, 10),
  ('40000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', 'photo', 'approved', 'c', 'k', 'kek', 'n', 's', 10, 10, 10);

select pg_temp.expect((select count(*) from public.media_tombstones) = 0, 'nothing deleted yet, no tombstones');
update public.media_objects set status = 'deleted' where id = '40000000-0000-0000-0000-000000000001';
delete from public.media_objects where id = '40000000-0000-0000-0000-000000000002';
update public.media_objects set status = 'pending' where id = '40000000-0000-0000-0000-000000000003';
select pg_temp.expect((select count(*) from public.media_tombstones) = 2, 'a deleted and a removed photo are listed; a status change is not');

set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.media_tombstones) = 2, 'any signed-in user can read the list (ids only)');
select pg_temp.expect(public.media_gone(array['40000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-000000000003', '40000000-0000-0000-0000-0000000000ff']::uuid[])
                        @> array['40000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-0000000000ff']::uuid[]
                      and not (public.media_gone(array['40000000-0000-0000-0000-000000000003']::uuid[]) @> array['40000000-0000-0000-0000-000000000003']::uuid[]),
                      'media_gone returns deleted, removed and unknown ids but not a live photo');
select pg_temp.expect_fail($$insert into public.media_tombstones (media_id) values (gen_random_uuid())$$, 'users cannot write tombstones');
select pg_temp.expect_fail($$delete from public.media_tombstones$$, 'users cannot delete tombstones');
reset role;
set role anon;
select pg_temp.expect_fail($$select * from public.media_tombstones$$, 'anonymous cannot read tombstones');
select pg_temp.expect_fail($$select public.media_gone(array[gen_random_uuid()])$$, 'anonymous cannot call media_gone');
reset role;
