-- migration-id: 20261225000000_seed_accounts_backup
-- description: Safety copy of the synthetic test accounts (emails ending @seed.vouby.invalid) before the owner-approved removal of
--   those accounts from production. Text rows only (profile, media list); the encrypted photo files are not copied.
-- tables: public.removed_seed_accounts_backup (new)
-- columns-added: none
-- backward-compat: Additive; nothing existing changes. The table is service-only (RLS on, no policies, no grants).
-- recovery: the table holds the profile rows needed to recreate the accounts; drop it when it is no longer needed.
-- user-data: none changed (the removal itself is a separate, owner-approved operation, not part of this migration).
-- =============================================================================

create table if not exists public.removed_seed_accounts_backup (
  user_id    uuid primary key,
  email      text,
  created_at timestamptz,
  profile    jsonb not null,
  media      jsonb,
  backed_up_at timestamptz not null default now()
);
alter table public.removed_seed_accounts_backup enable row level security;
revoke all on public.removed_seed_accounts_backup from public, anon, authenticated;

-- Only where auth.users has the email column (the real project); a bare test database skips the copy.
do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'auth' and table_name = 'users' and column_name = 'email') then
    execute $q$
      insert into public.removed_seed_accounts_backup (user_id, email, created_at, profile, media)
      select u.id, u.email, u.created_at, to_jsonb(p),
             (select jsonb_agg(to_jsonb(m) - 'wrapped_dek' - 'nonce') from public.media_objects m where m.owner_id = u.id)
        from auth.users u join public.profiles p on p.id = u.id
       where u.email like '%@seed.vouby.invalid'
      on conflict (user_id) do nothing
    $q$;
  end if;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261225000000_seed_accounts_backup', 'Backup table for the synthetic seed accounts before their removal', array['public.removed_seed_accounts_backup'], array[]::text[])
on conflict (migration_id) do nothing;
