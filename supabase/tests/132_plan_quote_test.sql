\set ON_ERROR_STOP 1
-- Peek -> Spotlight upgrade: the quote comes from stored prices and recorded payments; the renewal is the full price;
-- duplicate callbacks and duplicate plans do nothing; the payment log keeps every row.
insert into auth.users select ('00000000-0000-0000-0000-0000000000'||lpad(i::text,2,'0'))::uuid from generate_series(1,4) i;
insert into public.profile_dob (user_id, dob) select id, date '2000-01-15' from auth.users;
insert into public.profiles (id, full_name, age, city, bio, avatar_urls)
  select id, 'User '||right(id::text,2), 25, 'Kochi', '', array[gen_random_uuid()::text] from auth.users;

create or replace function pg_temp.expect_fail(sql text, label text) returns text language plpgsql as $$
begin execute sql; raise exception 'EXPECTED FAILURE DID NOT HAPPEN: %', label;
exception when others then if sqlerrm like 'EXPECTED FAILURE%' then raise; end if; return 'ok (blocked): ' || label || ' -> ' || sqlerrm; end $$;
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000'||u, false),
         set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000'||u, 'aal', 'aal1')::text, false); $$;
grant execute on all functions in schema pg_temp to authenticated;

-- prices are stored, readable, not writable by people
select pg_temp.expect((select monthly_rupees from public.plan_prices where tier = 'spotlight') = 149, 'Spotlight price stored');
select pg_temp.expect((select monthly_rupees from public.plan_prices where tier = 'peek') = 79, 'Peek price stored');
insert into public.app_private_settings (key, value) values ('payments_demo_until', to_char(now() at time zone 'utc', 'YYYY-MM-DD'))
  on conflict (key) do update set value = excluded.value;

set role authenticated;
select pg_temp.as_user('01');
select pg_temp.expect_fail($$update public.plan_prices set monthly_rupees = 1 where tier = 'spotlight'$$, 'prices cannot be edited by people');
select pg_temp.expect_fail($$insert into public.billing_events (event_id, user_id, tier, event_type, source) values ('x', auth.uid(), 'peek', 'INITIAL_PURCHASE', 'play')$$, 'people cannot write payment records');

-- no plan: normal purchase flow
select pg_temp.expect((select reason from public.plan_upgrade_quote()) = 'NO_PLAN', 'no plan: quote says NO_PLAN');
select pg_temp.expect(not (select can_upgrade from public.plan_upgrade_quote()), 'no plan: no upgrade offered');

-- Peek with a recorded payment of 79: 149 - 79 = 70 due now, renewal 149
select public.demo_activate_plan('peek');
select pg_temp.expect((select count(*) from public.billing_events where user_id = auth.uid()) = 1, 'the Peek payment is recorded');
select pg_temp.expect((select can_upgrade from public.plan_upgrade_quote()), 'Peek: upgrade available');
select pg_temp.expect((select eligible_paid from public.plan_upgrade_quote()) = 79, 'eligible payment is the recorded 79');
select pg_temp.expect((select upgrade_amount from public.plan_upgrade_quote()) = 70, 'upgrade amount = 149 - 79');
select pg_temp.expect((select renewal_amount from public.plan_upgrade_quote()) = 149, 'renewal stays the full Spotlight price');
-- buying Peek again changes nothing and adds no payment
select public.demo_activate_plan('peek');
select pg_temp.expect((select count(*) from public.billing_events where user_id = auth.uid()) = 1, 'a second Peek purchase is a no-op');

-- upgrade
select public.demo_activate_plan('spotlight');
select pg_temp.expect((select tier from public.my_limits()) = 'spotlight', 'upgraded to Spotlight');
select pg_temp.expect((select amount_rupees from public.billing_events where user_id = auth.uid() and event_type = 'UPGRADE') = 70, 'the upgrade payment recorded is 70');
select pg_temp.expect((select count(*) from public.billing_events where user_id = auth.uid()) = 2, 'history keeps both payments');
select pg_temp.expect((select reason from public.plan_upgrade_quote()) = 'ALREADY_SPOTLIGHT', 'Spotlight: quote says already Spotlight');
select public.demo_activate_plan('spotlight');
select pg_temp.expect((select count(*) from public.billing_events where user_id = auth.uid()) = 2, 'a duplicate Spotlight purchase is a no-op');
select pg_temp.expect((select premium_expires_at from public.profiles where id = auth.uid()) between now() + interval '29 days' and now() + interval '31 days', 'renewal date is 30 days out');

-- a Peek subscriber with no recorded payment (older subscriber): nothing eligible, full price due
reset role;
update public.profiles set is_premium = true, premium_tier = 'peek', premium_expires_at = now() + interval '10 days'
 where id = '00000000-0000-0000-0000-000000000003';
set role authenticated;
select pg_temp.as_user('03');
select pg_temp.expect((select eligible_paid from public.plan_upgrade_quote()) = 0, 'no payment record: nothing eligible');
select pg_temp.expect((select upgrade_amount from public.plan_upgrade_quote()) = 149, 'so the full Spotlight price is due');

-- the price is read from the table, not a constant
reset role;
update public.plan_prices set monthly_rupees = 199 where tier = 'spotlight';
set role authenticated;
select pg_temp.as_user('03');
select pg_temp.expect((select upgrade_amount from public.plan_upgrade_quote()) = 199, 'a changed price flows into the quote');
reset role;
update public.plan_prices set monthly_rupees = 149 where tier = 'spotlight';

-- limits as specified
select pg_temp.expect((select rewinds_per_month from public.plan_limits('spotlight')) = 15, 'Spotlight 15 rewinds');
select pg_temp.expect((select rewinds_per_month from public.plan_limits('peek')) = 15, 'Peek 15 rewinds');
select pg_temp.expect((select spotlights_per_month from public.plan_limits('peek')) = 5, 'Peek 5 Spotlights');
select pg_temp.expect((select spotlights_per_month from public.plan_limits('spotlight')) = 4, 'Spotlight 4 Spotlights');
select pg_temp.expect((select notes_per_week from public.plan_limits('spotlight')) = 1 and (select notes_per_week from public.plan_limits('peek')) = 1, '1 intro note a week on both');
select pg_temp.expect((select notes_per_week from public.plan_limits('free')) = 0, 'Free: no notes');
select 'quote tests passed' as result;
