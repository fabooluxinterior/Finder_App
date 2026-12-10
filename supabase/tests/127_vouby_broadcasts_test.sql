\set ON_ERROR_STOP 1
-- Vouby broadcasts: admin-only send, validation, audiences, receipts and tracking, scheduling, test sends, privacy.
-- 01 free  02 Fast-Track  03 free  04 admin (MFA)  05 free, not onboarded
alter table auth.users add column if not exists phone text;
insert into auth.users (id, phone) select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid, '9188774'||lpad(i::text,3,'0') from generate_series(1,5) i;
insert into public.profile_dob (user_id, dob) select id, date '1998-01-01' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, avatar_urls, is_onboarded)
  select id, 'User '||right(id::text,2), 26, 'Kochi', '', array[gen_random_uuid()::text], right(id::text,2) <> '05' from auth.users;
update public.profiles set is_premium = true, premium_expires_at = now() + interval '30 days' where id = '00000000-0000-0000-0000-000000000002';
insert into public.staff_roles (user_id, role) values ('00000000-0000-0000-0000-000000000004', 'admin');
insert into storage.objects (bucket_id, name) values ('vouby_broadcasts', '11111111-2222-3333-4444-555555555555.png');

create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label || ' -> ' || sqlerrm; end $$;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.as_user(u text, aal text default 'aal1') returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', aal)::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

set role authenticated;
-- nobody but an admin with two-step verification can send, list or cancel
select pg_temp.as_user('01');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('announcement','Hi','Hello',null,null,null,'solid','all')$$, 'a normal user cannot send');
select pg_temp.expect_fail($$select * from public.mod_list_vouby_broadcasts()$$, 'a normal user cannot list sends');
select pg_temp.expect_fail($$select * from public.vouby_broadcasts$$, 'broadcast rows are not readable directly');
select pg_temp.expect_fail($$select * from public.vouby_broadcast_receipts$$, 'receipts are not readable directly');
select pg_temp.expect_fail($$select public.vouby_release(gen_random_uuid())$$, 'users cannot call the internal release');
select pg_temp.as_user('04', 'aal1');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('announcement','Hi','Hello',null,null,null,'solid','all')$$, 'admin without two-step cannot send');

-- validation (admin with two-step)
select pg_temp.as_user('04', 'aal2');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('sale','Hi','Hello',null,null,null,'solid','all')$$, 'unknown category refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','','Hello',null,null,null,'solid','all')$$, 'empty title refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer',repeat('x',61),'Hello',null,null,null,'solid','all')$$, 'long title refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi',repeat('x',501),null,null,null,'solid','all')$$, 'long message refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,'See it',null,'solid','all')$$, 'a label without a link refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,'See it','http://example.com','solid','all')$$, 'plain http link refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,'See it','javascript:alert(1)','solid','all')$$, 'javascript link refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,'See it','https://exa mple.com','solid','all')$$, 'link with spaces refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,repeat('x',25),'https://example.com','solid','all')$$, 'long label refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,'See it','https://example.com','round','all')$$, 'unknown button style refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello','99999999-2222-3333-4444-555555555555.png',null,null,'solid','all')$$, 'image that was never uploaded refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello','../secret.png',null,null,'solid','all')$$, 'odd image path refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,null,null,'solid','everyone')$$, 'unknown audience refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,null,null,'solid','user','9000000000')$$, 'unknown number refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,null,null,'solid','all',null,true,now() + interval '10 seconds')$$, 'a time under a minute away refused');
select pg_temp.expect_fail($$select * from public.mod_vouby_send('offer','Hi','Hello',null,null,null,'solid','all',null,true,now() + interval '90 days')$$, 'a time over 60 days away refused');

-- sends: audiences (05 is not onboarded so never counts)
select pg_temp.expect((select recipients from public.mod_vouby_send('offer','Free offer','Hello free users',null,'See offer','https://example.com/offer','solid','free')) = 3, 'free audience (incl. the admin account)');
select pg_temp.expect((select recipients from public.mod_vouby_send('update','Plan news','Hello plan users',null,null,null,'solid','plan')) = 1, 'plan audience');
select pg_temp.expect((select recipients from public.mod_vouby_send('announcement','Welcome','Hello all','11111111-2222-3333-4444-555555555555.png',null,null,'solid','all',null,false)) = 4, 'all audience, with an uploaded image, without a popup');
select pg_temp.expect((select recipients from public.mod_vouby_send('safety','Just you','Hello you',null,null,null,'solid','user','+91 91887 74002')) = 1, 'one user by mobile number');
-- a test goes only to the sender
select pg_temp.expect((select recipients from public.mod_vouby_send('event','Test','Only me',null,null,null,'solid','all',null,true,null,true)) = 1, 'a test reaches only the sender');
-- scheduled: nothing is delivered yet
select pg_temp.expect((select scheduled and recipients = 0 from public.mod_vouby_send('event','Later','Soon',null,null,null,'solid','all',null,true,now() + interval '2 hours')), 'a scheduled send is held back');
reset role;
select pg_temp.expect((select count(*) from public.vouby_broadcast_receipts) = 3 + 1 + 4 + 1 + 1, 'receipts created for each delivery');
select pg_temp.expect((select count(*) from public.vouby_broadcast_receipts r join public.vouby_broadcasts b on b.id = r.broadcast_id where b.title = 'Just you' and r.user_id = '00000000-0000-0000-0000-000000000002') = 1, 'the single-user message reached only that user');
select pg_temp.expect((select count(*) from public.user_notifications where kind = 'vouby') = 3 + 1 + 1 + 1, 'popup rows only where a popup was chosen (not for "Welcome")');
select pg_temp.expect((select count(*) from public.user_notifications where kind = 'announcement') = 0, 'no announcement rows are created');
select pg_temp.expect((select count(*) from public.security_events where kind in ('vouby_broadcast_sent','vouby_broadcast_scheduled')) = 6, 'every send is logged');

-- recipients read only their own copies and mark them
set role authenticated;
select pg_temp.as_user('02');
select pg_temp.expect((select count(*) from public.my_vouby_broadcasts()) = 3, 'the Fast-Track user got plan news, the welcome and the single-user message, not the free offer');
select pg_temp.as_user('03');
select pg_temp.expect((select count(*) from public.my_vouby_broadcasts()) = 2, 'a free user got the free offer and the welcome');
select pg_temp.expect((select title from public.my_vouby_broadcasts() where link_url is not null) = 'Free offer', 'the link comes with the message');
select pg_temp.expect((select count(*) from public.my_vouby_broadcasts(now() + interval '1 hour')) = 0, 'since filter works');
select pg_temp.expect_fail($$select public.vouby_broadcast_mark(gen_random_uuid(), 'share')$$, 'unknown action refused');
select public.vouby_broadcast_mark((select id from public.my_vouby_broadcasts() where title = 'Free offer'), 'open');
select public.vouby_broadcast_mark((select id from public.my_vouby_broadcasts() where title = 'Free offer'), 'click');
-- marking a broadcast you did not receive changes nothing (02 never got the free offer)
reset role;
create temp table free_offer as select id from public.vouby_broadcasts where title = 'Free offer';
grant select on free_offer to authenticated;
set role authenticated;
select pg_temp.as_user('02');
select public.vouby_broadcast_mark((select id from free_offer), 'click');
reset role;
select pg_temp.expect((select opened_at is not null and clicked_at is not null from public.vouby_broadcast_receipts r join public.vouby_broadcasts b on b.id = r.broadcast_id where b.title = 'Free offer' and r.user_id = '00000000-0000-0000-0000-000000000003'), 'open and click recorded');
select pg_temp.expect((select count(*) from public.vouby_broadcast_receipts where opened_at is not null) = 1, 'only that one person has opened');

-- the admin sees counts; cancel a scheduled send; the scheduler releases what is due
set role authenticated;
select pg_temp.as_user('04', 'aal2');
select pg_temp.expect((select opened = 1 and clicked = 1 and recipients = 3 from public.mod_list_vouby_broadcasts() where title = 'Free offer'), 'the list shows recipients, opened and clicked');
select pg_temp.expect(public.mod_vouby_cancel((select id from public.mod_list_vouby_broadcasts() where title = 'Later')), 'a scheduled send can be cancelled');
select pg_temp.expect(not public.mod_vouby_cancel((select id from public.mod_list_vouby_broadcasts() where title = 'Free offer')), 'a sent message cannot be cancelled');
select * from public.mod_vouby_send('event','Due soon','Scheduled',null,null,null,'solid','free',null,true,now() + interval '2 minutes');
reset role;
update public.vouby_broadcasts set release_at = now() - interval '1 minute' where title = 'Due soon';
select pg_temp.expect(public.service_release_vouby_broadcasts() = 3, 'the scheduler delivers what is due');
select pg_temp.expect(public.service_release_vouby_broadcasts() = 0, 'and only once');
select pg_temp.expect((select count(*) from public.user_notifications where kind = 'vouby' and title = 'Due soon') = 3, 'with its popup rows');
