-- migration-id: 20261216000000_call_authorize
-- description: Real voice calls, decided by the server. A call row is created only between two people who are connected,
--   whose waiting time (call_unlock_days) has passed, who have not blocked each other and neither of whom is suspended
--   or banned. The callee is rung through the existing notifications/push pipeline; the audio itself runs on ZEGOCLOUD
--   and the call-token edge function hands out a token only for a call this person takes part in. Existing functions
--   (start_demo_call and all others) are untouched; nothing existing is changed or removed.
-- tables: public.voice_calls (new; added to realtime)
-- columns-added: none
-- backward-compat: Additive. Older apps keep the demo call.
-- recovery: drop functions public.call_authorize(uuid), public.call_token_ok(), public.call_start(uuid),
--   public.call_respond(uuid, boolean), public.call_end(uuid), public.call_incoming(), public.call_get(uuid);
--   alter publication supabase_realtime drop table public.voice_calls; drop table public.voice_calls;
-- user-data: none changed.
-- =============================================================================

create table if not exists public.voice_calls (
  id          uuid primary key default gen_random_uuid(),
  caller_id   uuid not null references public.profiles (id) on delete cascade,
  callee_id   uuid not null references public.profiles (id) on delete cascade,
  state       text not null default 'ringing'
              check (state in ('ringing', 'accepted', 'declined', 'cancelled', 'missed', 'ended')),
  created_at  timestamptz not null default now(),
  answered_at timestamptz,
  ended_at    timestamptz,
  check (caller_id <> callee_id)
);
create index if not exists voice_calls_callee_idx on public.voice_calls (callee_id, created_at desc);
create index if not exists voice_calls_caller_idx on public.voice_calls (caller_id, created_at desc);
alter table public.voice_calls enable row level security;
drop policy if exists voice_calls_party_read on public.voice_calls;
create policy voice_calls_party_read on public.voice_calls for select to authenticated
  using (caller_id = auth.uid() or callee_id = auth.uid());
revoke all on public.voice_calls from public, anon;
revoke insert, update, delete, truncate on public.voice_calls from authenticated;
grant select on public.voice_calls to authenticated;

-- True when the signed-in person may take part in calls at all.
create or replace function public.call_token_ok()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and not public.is_moderation_hidden(auth.uid());
$$;

-- True when the signed-in person may call p_peer (or be called by them); raises a plain reason otherwise.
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

-- Rings p_peer. Returns the call id. A ringing call that nobody answered for 60 seconds counts as missed.
create or replace function public.call_start(p_peer uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_name text;
begin
  perform public.call_authorize(p_peer);
  update public.voice_calls set state = 'missed', ended_at = now()
   where state = 'ringing' and created_at < now() - interval '60 seconds'
     and (caller_id = auth.uid() or callee_id = auth.uid() or caller_id = p_peer or callee_id = p_peer);
  if exists (select 1 from public.voice_calls
              where state in ('ringing', 'accepted') and ended_at is null
                and (caller_id in (auth.uid(), p_peer) or callee_id in (auth.uid(), p_peer))
                and created_at > now() - interval '4 hours') then
    raise exception 'A call is already in progress' using errcode = '55000';
  end if;
  -- no more than 20 call attempts an hour
  if (select count(*) from public.voice_calls where caller_id = auth.uid() and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'Too many calls. Try again later.' using errcode = '54000';
  end if;
  insert into public.voice_calls (caller_id, callee_id) values (auth.uid(), p_peer) returning id into v_id;
  select split_part(full_name, ' ', 1) into v_name from public.profiles where id = auth.uid();
  insert into public.user_notifications (user_id, kind, title, body, dedupe_key)
  values (p_peer, 'call', coalesce(v_name, 'Someone') || ' is calling you 📞', 'Open Vouby to answer.', 'call:' || v_id::text)
  on conflict do nothing;
  return v_id;
end $$;

-- The callee answers (accept) or declines.
create or replace function public.call_respond(p_call uuid, p_accept boolean)
returns text language plpgsql security definer set search_path = public as $$
declare r public.voice_calls;
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '28000'; end if;
  select * into r from public.voice_calls where id = p_call and callee_id = auth.uid() for update;
  if not found then raise exception 'Not found' using errcode = '42501'; end if;
  if r.state <> 'ringing' then return r.state; end if;
  if r.created_at < now() - interval '60 seconds' then
    update public.voice_calls set state = 'missed', ended_at = now() where id = r.id;
    return 'missed';
  end if;
  if p_accept then
    perform public.call_authorize(r.caller_id); -- still allowed to talk (not blocked/suspended meanwhile)
    update public.voice_calls set state = 'accepted', answered_at = now() where id = r.id;
    return 'accepted';
  end if;
  update public.voice_calls set state = 'declined', ended_at = now() where id = r.id;
  return 'declined';
end $$;

-- Either person hangs up (caller cancelling a ringing call, callee declining it, or ending a live one).
create or replace function public.call_end(p_call uuid)
returns text language plpgsql security definer set search_path = public as $$
declare r public.voice_calls;
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '28000'; end if;
  select * into r from public.voice_calls where id = p_call and auth.uid() in (caller_id, callee_id) for update;
  if not found then raise exception 'Not found' using errcode = '42501'; end if;
  if r.state = 'ringing' then
    update public.voice_calls set state = case when r.caller_id = auth.uid() then 'cancelled' else 'declined' end, ended_at = now() where id = r.id;
    return case when r.caller_id = auth.uid() then 'cancelled' else 'declined' end;
  elsif r.state = 'accepted' then
    update public.voice_calls set state = 'ended', ended_at = now() where id = r.id;
    return 'ended';
  end if;
  return r.state;
end $$;

-- A call I am in (either side); ringing calls older than 60 seconds are reported as missed.
create or replace function public.call_get(p_call uuid)
returns table (id uuid, caller_id uuid, callee_id uuid, state text, caller_name text, created_at timestamptz, answered_at timestamptz)
language sql stable security definer set search_path = public as $$
  select c.id, c.caller_id, c.callee_id,
         case when c.state = 'ringing' and c.created_at < now() - interval '60 seconds' then 'missed' else c.state end,
         split_part(p.full_name, ' ', 1), c.created_at, c.answered_at
    from public.voice_calls c join public.profiles p on p.id = c.caller_id
   where c.id = p_call and auth.uid() in (c.caller_id, c.callee_id);
$$;

-- The call that is ringing for me right now, if any.
create or replace function public.call_incoming()
returns table (id uuid, caller_id uuid, caller_name text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select c.id, c.caller_id, split_part(p.full_name, ' ', 1), c.created_at
    from public.voice_calls c join public.profiles p on p.id = c.caller_id
   where c.callee_id = auth.uid() and c.state = 'ringing' and c.created_at > now() - interval '60 seconds'
     and not public.is_moderation_hidden(c.caller_id) and not public.is_blocked(auth.uid(), c.caller_id)
   order by c.created_at desc limit 1;
$$;

revoke all on function public.call_token_ok(), public.call_authorize(uuid), public.call_start(uuid), public.call_respond(uuid, boolean),
  public.call_end(uuid), public.call_get(uuid), public.call_incoming() from public, anon;
grant execute on function public.call_token_ok(), public.call_authorize(uuid), public.call_start(uuid), public.call_respond(uuid, boolean),
  public.call_end(uuid), public.call_get(uuid), public.call_incoming() to authenticated;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'voice_calls') then
    alter publication supabase_realtime add table public.voice_calls;
  end if;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261216000000_call_authorize', 'Server-decided real voice calls (ring, answer, end)', array['public.voice_calls'], array[]::text[])
on conflict (migration_id) do nothing;
