-- migration-id: 20261230000000_chat_backup
-- description: Encrypted chat backup. Each person can store ONE backup file (their chat history, locked on their phone with a
--   key that never reaches the server) so a reinstall or a new phone can restore it. The server only ever holds ciphertext.
--   Adds the table public.chat_backups (one row per person: when, how big, how many chats) and a private storage bucket
--   chat_backups (<uid>/backup.bin), both readable and writable only by that person.
-- tables: public.chat_backups (new table)
-- columns-added: none on existing tables
-- backward-compat: Additive only. No existing table, function, policy or bucket is touched; older app versions ignore it.
-- recovery: Additive, so no data to restore. To undo: drop table public.chat_backups; delete the bucket chat_backups (its files
--   are only backups of data that still lives on the phones).
-- user-data: none
-- =============================================================================

create table if not exists public.chat_backups (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  updated_at timestamptz not null default now(),
  bytes      integer not null default 0 check (bytes >= 0),
  chats      integer not null default 0 check (chats >= 0),
  format     smallint not null default 1
);

alter table public.chat_backups enable row level security;

drop policy if exists chat_backups_select_own on public.chat_backups;
create policy chat_backups_select_own on public.chat_backups for select to authenticated using (user_id = auth.uid());
drop policy if exists chat_backups_insert_own on public.chat_backups;
create policy chat_backups_insert_own on public.chat_backups for insert to authenticated with check (user_id = auth.uid());
drop policy if exists chat_backups_update_own on public.chat_backups;
create policy chat_backups_update_own on public.chat_backups for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists chat_backups_delete_own on public.chat_backups;
create policy chat_backups_delete_own on public.chat_backups for delete to authenticated using (user_id = auth.uid());

revoke all on public.chat_backups from anon;
grant select, insert, update, delete on public.chat_backups to authenticated;

-- Private bucket, 25 MB per file. Path: <uid>/backup.bin, so the first folder is the owner.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat_backups', 'chat_backups', false, 26214400, array['application/octet-stream'])
on conflict (id) do nothing;

drop policy if exists chat_backups_read on storage.objects;
create policy chat_backups_read on storage.objects for select to authenticated
  using (bucket_id = 'chat_backups' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists chat_backups_write on storage.objects;
create policy chat_backups_write on storage.objects for insert to authenticated
  with check (bucket_id = 'chat_backups' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists chat_backups_update on storage.objects;
create policy chat_backups_update on storage.objects for update to authenticated
  using (bucket_id = 'chat_backups' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'chat_backups' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists chat_backups_delete on storage.objects;
create policy chat_backups_delete on storage.objects for delete to authenticated
  using (bucket_id = 'chat_backups' and (storage.foldername(name))[1] = auth.uid()::text);

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261230000000_chat_backup', 'Encrypted chat backup: one backup file per person (table + private bucket)', array['public.chat_backups'], array[]::text[])
on conflict (migration_id) do nothing;
