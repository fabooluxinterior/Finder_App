-- Trigger functions are not callable by API roles; helper functions have a fixed search_path.
do $$
declare f text; bad int;
begin
  foreach f in array array['tg_media_tombstone','tg_profiles_verified_notice','tg_message_receipts'] loop
    if exists (select 1 from pg_proc where proname = f and pronamespace = 'public'::regnamespace
               and (has_function_privilege('anon', oid, 'execute') or has_function_privilege('authenticated', oid, 'execute'))) then
      raise exception 'trigger function % still callable by API roles', f;
    end if;
  end loop;
  select count(*) into bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname in ('age_from_dob','contains_contact_info','current_aal','lifestyle_options',
     'normalize_artists','normalize_tracks','profile_completion','report_priority','tg_block_mutation','tg_dob_locked','tg_message_receipts',
     'tg_messages_before_update','tg_swipes_before_update','tg_swipes_intro_guard','valid_lifestyle','valid_tag_list')
     and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%');
  if bad > 0 then raise exception '% helper functions still without search_path', bad; end if;
end $$;
select 'ok: trigger functions are not callable and helper functions have a fixed search_path';
do $$ begin
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prorettype = 'trigger'::regtype
             and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'a public trigger function is still callable by API roles';
  end if;
end $$;
select 'ok: no public trigger function is callable by API roles';
