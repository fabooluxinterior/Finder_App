-- migration-id: 20261226000000_security_hardening_small
-- description: Small security hardening (owner-approved list item): trigger functions are no longer callable from the API, and 16
--   helper functions get a fixed search_path so they cannot be tricked into using look-alike objects.
-- tables: none
-- columns-added: none
-- backward-compat: No data, table, column or function signature changes. Triggers keep firing (the EXECUTE right is not checked when a
--   trigger fires). The app never calls these functions directly.
-- recovery: grant execute on function public.<name>() to anon, authenticated;  alter function public.<name>(...) reset search_path;
-- user-data: none changed.
-- =============================================================================

-- 1. Trigger functions must never be callable through the API.
revoke execute on function public.tg_media_tombstone() from public, anon, authenticated;
revoke execute on function public.tg_profiles_verified_notice() from public, anon, authenticated;
revoke execute on function public.tg_message_receipts() from public, anon, authenticated;

-- 2. Fixed search_path on helper functions that had none (none of them is SECURITY DEFINER; behaviour is unchanged).
alter function public.age_from_dob(date) set search_path = public, pg_temp;
alter function public.contains_contact_info(text) set search_path = public, pg_temp;
alter function public.current_aal() set search_path = public, pg_temp;
alter function public.lifestyle_options() set search_path = public, pg_temp;
alter function public.normalize_artists(jsonb) set search_path = public, pg_temp;
alter function public.normalize_tracks(jsonb, boolean) set search_path = public, pg_temp;
alter function public.profile_completion(integer, text, text, jsonb, integer, integer, text, integer, boolean) set search_path = public, pg_temp;
alter function public.report_priority(text) set search_path = public, pg_temp;
alter function public.tg_block_mutation() set search_path = public, pg_temp;
alter function public.tg_dob_locked() set search_path = public, pg_temp;
alter function public.tg_message_receipts() set search_path = public, pg_temp;
alter function public.tg_messages_before_update() set search_path = public, pg_temp;
alter function public.tg_swipes_before_update() set search_path = public, pg_temp;
alter function public.tg_swipes_intro_guard() set search_path = public, pg_temp;
alter function public.valid_lifestyle(jsonb) set search_path = public, pg_temp;
alter function public.valid_tag_list(text[], integer) set search_path = public, pg_temp;

-- 3. my_media (SECURITY DEFINER view) was reviewed: it only exposes id, kind, status, created_at of the caller's own rows
--    (owner_id = auth.uid()), so it is kept as is.

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261226000000_security_hardening_small', 'Revoke API execute on trigger functions; fixed search_path on 16 helper functions', array[]::text[], array[]::text[])
on conflict (migration_id) do nothing;
