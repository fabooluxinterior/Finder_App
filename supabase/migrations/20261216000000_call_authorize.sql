-- migration-id: 20261216000000_call_authorize
-- description: Server-side permission check for real voice calls. A call may only be placed between two people who are
--   connected, whose waiting time (call_unlock_days) has passed, who have not blocked each other and neither of whom is
--   suspended or banned. The app asks this before it rings someone and again before it answers; the call-token edge
--   function only issues a token to an account that passes call_token_ok(). Nothing is stored; nothing existing changes.
-- tables: none
-- columns-added: none
-- backward-compat: Additive (two new functions). start_demo_call and every other function are untouched.
-- recovery: drop function public.call_authorize(uuid), public.call_token_ok();
-- user-data: none changed.
-- =============================================================================

-- True when the signed-in person may take part in calls at all.
create or replace function public.call_token_ok()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and not public.is_moderation_hidden(auth.uid());
$$;

-- True when the signed-in person may call (or be called by) p_peer; raises a plain reason otherwise.
create or replace function public.call_authorize(p_peer uuid)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_since timestamptz;
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '28000'; end if;
  if p_peer is null or p_peer = auth.uid() then raise exception 'Not allowed' using errcode = '42501'; end if;
  if public.is_moderation_hidden(auth.uid()) or public.is_moderation_hidden(p_peer) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  v_since := public.connected_since(p_peer); -- null when not connected or blocked either way
  if v_since is null then raise exception 'Not connected' using errcode = '42501'; end if;
  if v_since + make_interval(days => public.call_unlock_days()) > now() then
    raise exception 'Calling is not open yet' using errcode = '42501';
  end if;
  return true;
end $$;

revoke all on function public.call_token_ok(), public.call_authorize(uuid) from public, anon;
grant execute on function public.call_token_ok(), public.call_authorize(uuid) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261216000000_call_authorize', 'Server-side permission check for real voice calls', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
