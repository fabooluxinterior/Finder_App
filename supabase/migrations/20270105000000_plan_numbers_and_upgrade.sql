-- migration-id: 20270105000000_plan_numbers_and_upgrade
-- description: (1) Plan limits as specified by the owner: Vouby Spotlight 15 rewinds a month (Peek 15 too), Peek 5 District
--   Spotlights a month (Spotlight keeps 4), 1 intro note a week on both plans. (2) The Help answer that quotes those numbers is reworded, only while it is still the
--   exact default text. (3) Server-side plan prices (plan_prices) and a payment/event log (billing_events) so an upgrade
--   from Peek to Spotlight is calculated from stored prices and recorded payments, never from a constant in the app.
--   (4) plan_upgrade_quote(): Spotlight price minus the eligible Peek payment = amount due now; the monthly renewal is
--   always the full Spotlight price. (5) demo_activate_plan() now records the demo "payment" and refuses a duplicate.
-- tables: public.plan_prices (new), public.billing_events (new); public.support_bot_replies (one default row reworded)
-- columns-added: none on existing tables
-- backward-compat: Additive. plan_limits() / my_limits() keep their signatures (only two numbers change), so older app
--   versions keep working. demo_activate_plan(text) keeps its signature and result. No existing row is deleted.
-- recovery: drop table public.billing_events, public.plan_prices; drop function public.plan_upgrade_quote(text);
--   restore plan_limits() and demo_activate_plan() from 20270101000000 and 20270104000000. Plans keep working.
-- user-data: none changed
-- =============================================================================

-- 1. Limits. null swipes = unlimited. Free keeps 25 swipes, 3 rewinds, no notes, no Spotlights.
create or replace function public.plan_limits(p_tier text)
returns table (swipes_per_day int, rewinds_per_month int, spotlights_per_month int, notes_per_week int)
language sql immutable as $$
  select case when p_tier = 'free' then 25 end,
         case p_tier when 'spotlight' then 15 when 'peek' then 15 else 3 end,
         case p_tier when 'spotlight' then 4 when 'peek' then 5 else 0 end,
         case p_tier when 'spotlight' then 1 when 'peek' then 1 else 0 end;
$$;

-- 2. Help answer (exact match on the text written by 20270103000000, one narrow row).
update public.support_bot_replies
   set answer = 'Vouby Peek is ₹79 a month: unlimited swipes, 15 rewinds a month, your full likes list, who viewed you in the last 24 hours with one-tap Send Request, 5 District Spotlights a month and 1 intro note a week. Vouby Spotlight is ₹149 a month and includes everything in Peek, plus 15 rewinds, everyone who ever viewed you with how many times, 4 Spotlights, 1 intro note a week and Incognito. New accounts get a free 7-day trial of Peek features, and nothing is charged automatically.'
 where category = 'subscription' and title = 'What are Vouby Peek and Vouby Spotlight?'
   and answer = 'Vouby Peek is ₹79 a month: unlimited swipes, 15 rewinds a month, your full likes list, who viewed you in the last 24 hours with one-tap Send Request, 2 District Spotlights a month and 2 intro notes a week. Vouby Spotlight is ₹149 a month and includes everything in Peek, plus 30 rewinds, everyone who ever viewed you with how many times, 4 Spotlights, 10 notes a week and Incognito. New accounts get a free 7-day trial of Peek features, and nothing is charged automatically.';

-- 3. Prices and the payment log.
create table if not exists public.plan_prices (
  tier           text primary key check (tier in ('peek', 'spotlight')),
  monthly_rupees numeric(8, 2) not null check (monthly_rupees > 0),
  updated_at     timestamptz not null default now()
);
insert into public.plan_prices (tier, monthly_rupees) values ('peek', 79), ('spotlight', 149)
on conflict (tier) do nothing;
alter table public.plan_prices enable row level security;
drop policy if exists plan_prices_read on public.plan_prices;
create policy plan_prices_read on public.plan_prices for select to authenticated using (true);
revoke insert, update, delete, truncate on public.plan_prices from anon, authenticated;

-- One row per payment event (RevenueCat event id, or a demo id). event_id is unique, so a repeated callback is a no-op.
create table if not exists public.billing_events (
  id            bigint generated always as identity primary key,
  event_id      text not null unique,
  user_id       uuid not null,
  tier          text not null check (tier in ('peek', 'spotlight')),
  event_type    text not null,
  amount_rupees numeric(10, 2),
  currency      text,
  source        text not null check (source in ('play', 'demo')),
  period_end    timestamptz,
  created_at    timestamptz not null default now()
);
create index if not exists billing_events_user_idx on public.billing_events (user_id, created_at desc);
alter table public.billing_events enable row level security;
drop policy if exists billing_events_own on public.billing_events;
create policy billing_events_own on public.billing_events for select to authenticated using (user_id = auth.uid());
revoke insert, update, delete, truncate on public.billing_events from anon, authenticated;

-- 4. The quote. Reads only stored prices and stored payments. The renewal amount is the full target price.
create or replace function public.plan_upgrade_quote(p_target text default 'spotlight')
returns table (
  current_tier text, target_tier text, target_price numeric, eligible_paid numeric, upgrade_amount numeric,
  renewal_amount numeric, can_upgrade boolean, reason text, plan_ends_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_prof public.profiles%rowtype;
  v_cur text := 'none';
  v_price numeric;
  v_paid numeric := 0;
begin
  if v_uid is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  if p_target is distinct from 'spotlight' then raise exception 'Only an upgrade to Spotlight is supported' using errcode = '22023'; end if;
  select * into v_prof from public.profiles where id = v_uid;
  select monthly_rupees into v_price from public.plan_prices where tier = 'spotlight';
  if v_prof.id is not null and v_prof.is_premium and (v_prof.premium_expires_at is null or v_prof.premium_expires_at > now()) then
    v_cur := coalesce(v_prof.premium_tier, 'peek');
  end if;
  if v_cur = 'peek' then
    select b.amount_rupees into v_paid from public.billing_events b
     where b.user_id = v_uid and b.tier = 'peek' and (b.period_end is null or b.period_end > now())
     order by b.created_at desc limit 1;
    v_paid := coalesce(v_paid, 0);
  end if;
  return query select v_cur, 'spotlight'::text, v_price, v_paid, greatest(v_price - v_paid, 0), v_price,
         (v_cur = 'peek'),
         case v_cur when 'spotlight' then 'ALREADY_SPOTLIGHT' when 'none' then 'NO_PLAN' else null end,
         case when v_cur <> 'none' then v_prof.premium_expires_at end;
end $$;
revoke all on function public.plan_upgrade_quote(text) from public, anon;
grant execute on function public.plan_upgrade_quote(text) to authenticated;

-- 5. Demo purchase: records the demo payment, never stacks a second plan of the same or a lower kind.
create or replace function public.demo_activate_plan(p_tier text)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  v_until timestamptz := now() + interval '30 days';
  v_prof public.profiles%rowtype;
  v_active boolean;
  v_cur text;
  v_price numeric;
  v_amount numeric;
  v_paid numeric := 0;
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  if p_tier is null or p_tier not in ('peek', 'spotlight') then
    raise exception 'Unknown plan' using errcode = '22023';
  end if;
  if public.payments_mode() <> 'demo' then
    raise exception 'Demo payments are off' using errcode = '42501', hint = 'DEMO_PAYMENTS_OFF';
  end if;
  perform public.enforce_rate_limit('demo_plan', 10, interval '1 day');
  select * into v_prof from public.profiles where id = auth.uid() for update;
  if not found then raise exception 'Create your profile first' using errcode = 'P0002'; end if;
  v_active := v_prof.is_premium and (v_prof.premium_expires_at is null or v_prof.premium_expires_at > now());
  v_cur := case when v_active then coalesce(v_prof.premium_tier, 'peek') end;
  -- Already on this plan, or on Spotlight and asking for Peek: nothing to buy, nothing changes.
  if v_cur = p_tier or v_cur = 'spotlight' then
    return v_prof.premium_expires_at;
  end if;
  select monthly_rupees into v_price from public.plan_prices where tier = p_tier;
  v_amount := v_price;
  if p_tier = 'spotlight' and v_cur = 'peek' then
    select u.upgrade_amount into v_amount from public.plan_upgrade_quote('spotlight') u;
  end if;
  update public.profiles
     set is_premium = true, premium_expires_at = v_until, premium_tier = p_tier
   where id = auth.uid();
  insert into public.billing_events (event_id, user_id, tier, event_type, amount_rupees, currency, source, period_end)
  values ('demo:' || auth.uid() || ':' || gen_random_uuid(), auth.uid(), p_tier,
          case when v_cur = 'peek' then 'UPGRADE' else 'INITIAL_PURCHASE' end, v_amount, 'INR', 'demo', v_until);
  perform public.log_security_event('demo_plan_activated', 'info', jsonb_build_object('tier', p_tier, 'amount', v_amount), auth.uid());
  return v_until;
end $$;
revoke all on function public.demo_activate_plan(text) from public, anon;
grant execute on function public.demo_activate_plan(text) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20270105000000_plan_numbers_and_upgrade',
        'Spotlight 15 rewinds, Peek 5 Spotlights, 1 intro note a week; plan prices and billing events tables; plan_upgrade_quote(); demo purchases recorded',
        array['public.plan_prices', 'public.billing_events', 'public.support_bot_replies'], array[]::text[])
on conflict (migration_id) do nothing;
