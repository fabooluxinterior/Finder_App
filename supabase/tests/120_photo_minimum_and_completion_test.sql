\set ON_ERROR_STOP 1
alter table auth.users add column if not exists email text;
insert into auth.users (id, email) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, 'u'||i||'@example.com' from generate_series(1,3) i;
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

alter table public.media_objects disable trigger media_auto_approve;
-- user 01 (onboarded) has 5 live photos; user 02 (onboarded) has exactly 4; user 03 is still in onboarding with 4.
insert into public.media_objects (id, owner_id, kind, status, storage_path, wrapped_dek, kek_id, nonce, sha256, width, height, bytes, moderation)
select ('e000000'||u||'-0000-0000-0000-00000000000'||n)::uuid, ('00000000-0000-0000-0000-0000000000'||lpad(u::text,2,'0'))::uuid, 'photo', 'approved', 'z'||u||n, 'k', 'kek', 'n', 's', 10, 10, 10, '{"provider":"none"}'
  from (values (1,5),(2,4),(3,4)) t(u, cnt), generate_series(1, 5) n where n <= cnt;
update public.profiles p set photo_urls = (select array_agg(id::text order by created_at, id) from public.media_objects m where m.owner_id = p.id and m.kind = 'photo');
update public.profiles set is_onboarded = true where id in ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002');
alter table public.media_objects enable trigger media_auto_approve;

create temp table pm as select owner_id, id, row_number() over (partition by owner_id order by created_at, id) rn from public.media_objects where kind = 'photo';
grant select on pm to authenticated;
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect_fail($$select public.remove_photo((select id from pm where owner_id = '00000000-0000-0000-0000-000000000002' and rn = 1))$$, 'an onboarded profile with four photos cannot remove one');
select pg_temp.as_user('01');
select pg_temp.expect(length(public.remove_photo((select id from pm where owner_id = '00000000-0000-0000-0000-000000000001' and rn = 1))) > 0, 'with five photos one can be removed');
select pg_temp.expect_fail($$select public.remove_photo((select id from pm where owner_id = '00000000-0000-0000-0000-000000000001' and rn = 2))$$, 'and then four stay');
select pg_temp.as_user('03');
select pg_temp.expect(length(public.remove_photo((select id from pm where owner_id = '00000000-0000-0000-0000-000000000003' and rn = 1))) > 0, 'in onboarding photos can be removed freely');
reset role;

-- completion: dead ids do not earn points, and the total is clamped
select pg_temp.expect(public.profile_completion(4, 'x', 'y', '{"a":1,"b":2,"c":3,"d":4,"e":5,"f":6}', 2, 9, repeat('b', 30), 5, true) = 100, 'a full profile is exactly 100');
select pg_temp.expect(public.profile_completion(99, 'x', 'y', '{"a":1,"b":2,"c":3,"d":4,"e":5,"f":6,"g":7,"h":8}', 2, 99, repeat('b', 30), 99, true) = 100, 'too-large inputs never pass 100');
select pg_temp.expect(public.profile_completion(0, null, null, null, 0, 0, null, 0, false) = 0, 'an empty profile is 0');
select pg_temp.expect(public.profile_completion(3, null, null, null, 0, 0, null, 0, false) = 23, '3 photos = 22.5 rounds to 23 (half rounds up, same as Dart)');
update public.profiles set photo_urls = array['ghost1','ghost2','ghost3','ghost4'] where id = '00000000-0000-0000-0000-000000000003';
select pg_temp.expect((select completion_score from public.profiles where id = '00000000-0000-0000-0000-000000000003') = 0, 'ids that are not real photos earn nothing');
