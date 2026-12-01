-- migration-id: 20261228000000_admin_charts
-- description: Read-only daily counts for the dashboard charts (new users, reports, tickets, staff actions, photo uploads, Premium grants).
-- tables: none
-- columns-added: none
-- backward-compat: Additive. One new read-only function; nothing existing changes.
-- recovery: drop function public.admin_daily_counts(int);
-- user-data: none changed; the function only counts rows and returns no personal data.
-- =============================================================================

create or replace function public.admin_daily_counts(p_days int default 14)
returns table (day date, new_users int, reports int, tickets int, staff_actions int, photo_uploads int, premium_grants int)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare n int := least(greatest(coalesce(p_days, 14), 1), 90);
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    with d as (select (current_date - g)::date as day from generate_series(0, n - 1) g)
    select d.day,
      (select count(*)::int from public.profiles x where (x.created_at at time zone 'utc')::date = d.day),
      (select count(*)::int from public.reports x where (x.created_at at time zone 'utc')::date = d.day),
      (select count(*)::int from public.support_tickets x where (x.created_at at time zone 'utc')::date = d.day),
      (select count(*)::int from public.moderation_actions x where (x.created_at at time zone 'utc')::date = d.day),
      (select count(*)::int from public.media_objects x where x.kind = 'photo' and (x.created_at at time zone 'utc')::date = d.day),
      case when public.is_staff('admin')
           then (select count(*)::int from public.comp_premium_events x where x.event = 'granted' and (x.created_at at time zone 'utc')::date = d.day)
           else 0 end
    from d order by d.day;
end $$;
revoke execute on function public.admin_daily_counts(int) from public, anon;
grant execute on function public.admin_daily_counts(int) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261228000000_admin_charts', 'Read-only daily counts for the dashboard charts', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
