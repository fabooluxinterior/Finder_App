\set ON_ERROR_STOP 1
insert into auth.users select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid from generate_series(1,3) i;
insert into public.profile_dob (user_id, dob) select id, date '2000-01-15' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, avatar_urls)
  select id, 'User '||right(id::text,2), 25, 'Kochi', '', array[gen_random_uuid()::text] from auth.users;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal1')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

set role authenticated;
select pg_temp.as_user('01');
select public.save_music_taste(
  '[{"id":"1","name":"A. R. Rahman","photo":"https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/AR.jpg/300px-AR.jpg","credit":"Jane","license":"CC BY-SA 4.0","source":"https://commons.wikimedia.org/wiki/File:AR.jpg"},
    {"id":"2","name":"Evil","photo":"https://evil.example/x.jpg","source":"javascript:alert(1)"},
    {"id":"bad id!","name":"Dropped"},{"id":"4","name":""}]'::jsonb,
  '[{"id":"10","name":"Kesariya","artist":"Arijit Singh","art":"https://is1-ssl.mzstatic.com/image/a/300x300bb.jpg","url":"https://music.apple.com/in/song/10"},
    {"id":"11","name":"Bad","art":"http://x/y.jpg","url":"https://evil.example/s"}]'::jsonb);
select pg_temp.expect(jsonb_array_length(public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists') = 2, 'valid artists kept, invalid id / empty name dropped');
select pg_temp.expect((public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists' -> 1 -> 'photo') = 'null'::jsonb, 'a photo from a foreign host is removed');
select pg_temp.expect((public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists' -> 1 -> 'source') = 'null'::jsonb, 'a javascript: source is removed');
select pg_temp.expect((public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'songs' -> 1 -> 'url') = 'null'::jsonb and (public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'songs' -> 1 -> 'art') = 'null'::jsonb, 'song art/url on other hosts or http are removed');
select pg_temp.expect((public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'songs' -> 0 ->> 'url') = 'https://music.apple.com/in/song/10', 'a real Apple Music link is kept');
-- more than 6 are capped
select public.save_music_taste((select jsonb_agg(jsonb_build_object('id', i::text, 'name', 'N'||i)) from generate_series(1,9) i), '[]');
select pg_temp.expect(jsonb_array_length(public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists') = 6, 'at most 6 artists are stored');
-- not-array input is refused
do $$ begin
  begin perform public.save_music_taste('{"a":1}'::jsonb, '[]'); raise exception 'NOT BLOCKED';
  exception when sqlstate '22023' then null; end;
end $$;
-- other people see it (not blocked), strangers cannot write it
select pg_temp.as_user('02');
select pg_temp.expect(jsonb_array_length(public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists') = 6, 'another member can see the picks');
select public.save_music_taste('[]', '[]');
select pg_temp.expect(jsonb_array_length(public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists') = 6, 'saving as someone else never changes my picks');
reset role;
select pg_temp.expect((select music_linked from public.profiles where id = '00000000-0000-0000-0000-000000000001'), 'picks count toward the music part of completion');
select pg_temp.expect(not (select music_linked from public.profiles where id = '00000000-0000-0000-0000-000000000002'), 'empty picks do not');
-- blocked pair: nothing is returned
insert into public.blocks (blocker_id, blocked_id) values ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003');
set role authenticated;
select pg_temp.as_user('03');
select pg_temp.expect(jsonb_array_length(public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists') = 0, 'a blocked person gets an empty list');
-- signed out
select set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claims', '{}', false);
select pg_temp.expect(jsonb_array_length(public.music_taste_of('00000000-0000-0000-0000-000000000001') -> 'artists') = 0, 'signed-out callers get nothing');
