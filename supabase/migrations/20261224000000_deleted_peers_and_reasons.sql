-- migration-id: 20261224000000_deleted_peers_and_reasons
-- description: When someone deletes their account, the people they were connected to keep their chat (their messages are stored
--   on their own phone) and see "This user deleted their account" instead of the chat disappearing. This adds deleted_peers
--   (one row per surviving person and deleted person: just the two ids and the time, no name, photo or message) and makes
--   prepare_account_deletion() fill it before the account goes. It also adds account_deletion_reasons, an anonymous list of
--   why people left (no user id is stored), filled by the delete-account function.
-- tables: public.deleted_peers (new), public.account_deletion_reasons (new)
-- columns-added: none
-- backward-compat: Additive. prepare_account_deletion keeps its signature and everything it did before (MFA check, security
--   log, media marked deleted, paths returned). Older app versions ignore deleted_peers and behave as before.
-- recovery: alter publication supabase_realtime drop table public.deleted_peers; drop table public.deleted_peers, public.account_deletion_reasons; re-apply prepare_account_deletion from
--   20261108000000_security.sql.
-- user-data: none changed for existing accounts. After this, a deleted account leaves behind only a (surviving id, deleted id,
--   time) row for each person it was connected to.
-- =============================================================================

-- The person the row points to (peer_id) is gone, so there is deliberately no foreign key on it. The row belongs to the
-- surviving person (owner_id) and disappears with their own account.
create table if not exists public.deleted_peers (
  owner_id   uuid not null references public.profiles (id) on delete cascade,
  peer_id    uuid not null,
  deleted_at timestamptz not null default now(),
  primary key (owner_id, peer_id)
);
alter table public.deleted_peers enable row level security;
drop policy if exists deleted_peers_owner_read on public.deleted_peers;
create policy deleted_peers_owner_read on public.deleted_peers for select to authenticated using (owner_id = auth.uid());
-- A person may remove the dead chat from their own list (nothing else is writable by the app).
drop policy if exists deleted_peers_owner_delete on public.deleted_peers;
create policy deleted_peers_owner_delete on public.deleted_peers for delete to authenticated using (owner_id = auth.uid());
revoke all on public.deleted_peers from public, anon, authenticated;
grant select, delete on public.deleted_peers to authenticated;

-- A chat that is open when the other person deletes their account switches to its "deleted account" view at once.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'deleted_peers') then
    alter publication supabase_realtime add table public.deleted_peers;
  end if;
end $$;

-- Why people leave. No user id, on purpose: only the service role (the delete-account function) can write or read it.
create table if not exists public.account_deletion_reasons (
  id         uuid primary key default gen_random_uuid(),
  reason     text not null check (reason in ('found_match', 'taking_break', 'not_enjoying', 'privacy', 'too_many_notifications', 'other', 'no_answer')),
  details    text check (details is null or char_length(details) <= 300),
  created_at timestamptz not null default now()
);
alter table public.account_deletion_reasons enable row level security;
revoke all on public.account_deletion_reasons from public, anon, authenticated;

-- Same as before, plus: remember (for each person this account was connected to, unless one blocked the other) that this
-- account is about to be deleted.
create or replace function public.prepare_account_deletion()
returns setof text language plpgsql security definer set search_path = public as $$
begin
  if not public.mfa_satisfied() then
    raise exception 'MFA required' using errcode = '42501', hint = 'MFA_REQUIRED';
  end if;
  perform public.log_security_event('account_deletion', 'info', '{}');
  insert into public.deleted_peers (owner_id, peer_id)
  select p.other, auth.uid()
    from (select distinct case when s.sender_id = auth.uid() then s.receiver_id else s.sender_id end as other
            from public.swipes_and_requests s
           where s.action = 'accepted' and auth.uid() in (s.sender_id, s.receiver_id)) p
   where p.other <> auth.uid()
     and exists (select 1 from public.profiles pr where pr.id = p.other)
     and not exists (select 1 from public.blocks b
                      where (b.blocker_id = p.other and b.blocked_id = auth.uid()) or (b.blocker_id = auth.uid() and b.blocked_id = p.other))
  on conflict do nothing;
  update public.media_objects set status = 'deleted' where owner_id = auth.uid();
  return query select storage_path from public.media_objects where owner_id = auth.uid();
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261224000000_deleted_peers_and_reasons', 'deleted_peers (keep the chat of a deleted account for the other person) and anonymous deletion reasons',
        array['public.deleted_peers', 'public.account_deletion_reasons'], array[]::text[])
on conflict (migration_id) do nothing;
