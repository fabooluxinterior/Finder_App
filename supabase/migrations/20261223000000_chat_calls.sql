-- migration-id: 20261223000000_chat_calls
-- description: Call-log bubbles in the chat. A new read-only function chat_calls(peer, before, limit) lists the finished voice
--   calls between the signed-in person and one peer (newest first) so the chat can show them next to the messages. It is
--   SECURITY INVOKER, so the existing row-level-security policy on voice_calls (only the two people in a call can read it)
--   still decides what is returned. voice_calls is also added to the realtime publication so an open chat shows a call
--   the moment it ends (the same row-level rule applies to what realtime delivers).
-- tables: none created (voice_calls only joins the realtime publication)
-- columns-added: none
-- backward-compat: Additive. A new function; no existing function, table, column or policy changes.
-- recovery: drop function public.chat_calls(uuid, timestamptz, int); alter publication supabase_realtime drop table public.voice_calls;
-- user-data: none changed.
-- =============================================================================

-- Finished calls only. A call that was left "ringing" for over a minute (the other phone never answered or the app was
-- closed) is reported as missed, the same way call_get does, so it never stays hidden for ever.
create or replace function public.chat_calls(p_peer uuid, p_before timestamptz default now(), p_limit int default 50)
returns table (id uuid, caller_id uuid, state text, created_at timestamptz, answered_at timestamptz, ended_at timestamptz)
language sql stable security invoker set search_path = public as $$
  select c.id, c.caller_id,
         case when c.state = 'ringing' then 'missed' else c.state end,
         c.created_at, c.answered_at, c.ended_at
    from public.voice_calls c
   where ((c.caller_id = auth.uid() and c.callee_id = p_peer) or (c.caller_id = p_peer and c.callee_id = auth.uid()))
     and c.created_at < coalesce(p_before, now())
     and (c.state not in ('ringing', 'accepted') or (c.state = 'ringing' and c.created_at < now() - interval '60 seconds'))
   order by c.created_at desc
   limit least(greatest(coalesce(p_limit, 50), 1), 200);
$$;

revoke all on function public.chat_calls(uuid, timestamptz, int) from public, anon;
grant execute on function public.chat_calls(uuid, timestamptz, int) to authenticated;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'voice_calls') then
    alter publication supabase_realtime add table public.voice_calls;
  end if;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261223000000_chat_calls', 'chat_calls RPC (finished calls with one peer, RLS applies) and voice_calls in realtime', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
