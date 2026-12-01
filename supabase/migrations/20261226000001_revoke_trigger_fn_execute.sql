-- migration-id: 20261226000001_revoke_trigger_fn_execute
-- description: Remaining trigger functions in public are no longer callable by signed-in API users (triggers still fire).
-- tables: none
-- columns-added: none
-- backward-compat: No data or signature changes; the EXECUTE right is not checked when a trigger fires; the app never calls them.
-- recovery: grant execute on function public.<name>() to authenticated;
-- user-data: none changed.
-- =============================================================================

do $$
declare r record;
begin
  for r in select p.oid::regprocedure as fn from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prorettype = 'trigger'::regtype loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.fn);
  end loop;
end $$;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261226000001_revoke_trigger_fn_execute', 'Revoke API execute on all public trigger functions', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
