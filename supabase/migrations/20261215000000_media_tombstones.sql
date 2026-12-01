-- migration-id: 20261215000000_media_tombstones
-- description: When a photo is deleted (by its owner, by staff, by account deletion or by cleanup) the phones that hold a
--   copy of it must drop that copy at once. This adds a small list of deleted photo ids (random ids only, nothing about
--   who or what), filled by a trigger and broadcast live, plus a function the app calls on start and resume to ask
--   which of its cached photos are gone. Nothing is deleted or rewritten.
-- tables: public.media_tombstones (new; added to realtime)
-- columns-added: none
-- backward-compat: Additive. Older apps ignore it; no existing function or policy changes.
-- recovery: drop trigger media_tombstone on public.media_objects; drop function public.tg_media_tombstone(),
--   public.media_gone(uuid[]); alter publication supabase_realtime drop table public.media_tombstones;
--   drop table public.media_tombstones;
-- user-data: none changed.
-- =============================================================================

create table if not exists public.media_tombstones (
  media_id   uuid primary key,
  deleted_at timestamptz not null default now()
);
alter table public.media_tombstones enable row level security;
drop policy if exists media_tombstones_read on public.media_tombstones;
create policy media_tombstones_read on public.media_tombstones for select to authenticated using (true);
revoke all on public.media_tombstones from public, anon;
revoke insert, update, delete, truncate on public.media_tombstones from authenticated;
grant select on public.media_tombstones to authenticated;

create or replace function public.tg_media_tombstone()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    insert into public.media_tombstones (media_id) values (old.id) on conflict do nothing;
    return old;
  end if;
  if new.status = 'deleted' and old.status is distinct from 'deleted' then
    insert into public.media_tombstones (media_id) values (new.id) on conflict do nothing;
  end if;
  return new;
end $$;
drop trigger if exists media_tombstone on public.media_objects;
create trigger media_tombstone after update of status or delete on public.media_objects
  for each row execute function public.tg_media_tombstone();

-- Photos that were already deleted before this existed.
insert into public.media_tombstones (media_id)
select id from public.media_objects where status = 'deleted'
on conflict do nothing;

-- Which of these ids no longer exist (deleted, or the row is gone)? Up to 500 at a time.
create or replace function public.media_gone(p_ids uuid[])
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(i), '{}')
    from unnest(case when cardinality(p_ids) > 500 then p_ids[1:500] else p_ids end) as i
   where exists (select 1 from public.media_tombstones t where t.media_id = i)
      or not exists (select 1 from public.media_objects m where m.id = i);
$$;
revoke all on function public.media_gone(uuid[]) from public, anon;
grant execute on function public.media_gone(uuid[]) to authenticated;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'media_tombstones') then
    alter publication supabase_realtime add table public.media_tombstones;
  end if;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261215000000_media_tombstones', 'Deleted-photo ids broadcast live so phones drop their cached copies', array['public.media_tombstones'], array[]::text[])
on conflict (migration_id) do nothing;
