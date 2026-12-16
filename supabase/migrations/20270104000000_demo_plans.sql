-- migration-id: 20270104000000_demo_plans
-- description: Demo payments for the two plans. While the server-side demo window is open (payments_demo_until, the same
--   switch as before), a signed-in person can "buy" Vouby Peek or Vouby Spotlight for 30 days without paying, and the
--   server turns the plan's features on. Nothing is charged, the app cannot grant itself a plan (the server decides),
--   and it stops working when the window closes. Real payments (RevenueCat / Google Play) are untouched.
-- tables: none (one function added; uses public.profiles, public.app_private_settings and public.security_events)
-- columns-added: none
-- backward-compat: Additive. demo_activate_fast_track() keeps its signature and behaviour (older app versions still
--   use it, and get Peek). A plan bought here is replaced by the real one when the RevenueCat webhook reports it.
-- recovery: drop function public.demo_activate_plan(text). People keep their normal is_premium / premium_expires_at /
--   premium_tier values (a demo plan simply expires after 30 days).
-- user-data: none
-- =============================================================================

-- p_tier: 'peek' or 'spotlight'. Never shortens a plan that already runs longer, and never lowers a longer Spotlight to Peek.
create or replace function public.demo_activate_plan(p_tier text)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  v_until timestamptz := now() + interval '30 days';
  v_prof public.profiles%rowtype;
  v_longer boolean;
  v_keep_spotlight boolean;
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
  v_longer := v_prof.is_premium and (v_prof.premium_expires_at is null or v_prof.premium_expires_at > v_until);
  v_keep_spotlight := v_longer and v_prof.premium_tier = 'spotlight' and p_tier = 'peek';
  update public.profiles
     set is_premium = true,
         premium_expires_at = case when v_longer then premium_expires_at else v_until end,
         premium_tier = case when v_keep_spotlight then premium_tier else p_tier end
   where id = auth.uid();
  perform public.log_security_event('demo_plan_activated', 'info', jsonb_build_object('tier', p_tier), auth.uid());
  return case when v_longer then v_prof.premium_expires_at else v_until end;
end $$;

revoke all on function public.demo_activate_plan(text) from public, anon;
grant execute on function public.demo_activate_plan(text) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20270104000000_demo_plans',
        'demo_activate_plan(tier): closed-testing demo purchase of Vouby Peek or Vouby Spotlight for 30 days, server-controlled',
        array['public.profiles'], array[]::text[])
on conflict (migration_id) do nothing;
