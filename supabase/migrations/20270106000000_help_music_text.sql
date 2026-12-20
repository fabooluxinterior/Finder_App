-- migration-id: 20270106000000_help_music_text
-- description: Spotify is not offered in the app any more. The Help Center answer "Spotify won't connect" is reworded to
--   describe the music picker that exists (Music Taste), only while it is still exactly the original default text.
-- tables: public.support_bot_replies (one default answer reworded; a row staff edited in the dashboard is left alone)
-- columns-added: none
-- backward-compat: Text only. No table, column, signature or entitlement changes; older app versions just read the new text.
-- recovery: Restore the old wording from 20261209000000_support_system.sql. No user data is read or changed.
-- user-data: none changed
-- =============================================================================

update public.support_bot_replies
   set title = 'How do I add my music?',
       keywords = array['music','artists','songs','favourite','favorite','music taste'],
       answer = 'Open You → Edit profile and use the music section to search and pick your favourite artists and songs. You do not need to log in anywhere. Still stuck? Raise a support ticket.'
 where category = 'technical' and title = 'Spotify won’t connect'
   and answer = 'Tap Connect Spotify in your profile. If Spotify refuses access, you can instead pick your favourite artists and songs without logging in. Still stuck? Raise a support ticket.';

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20270106000000_help_music_text',
        'Help answer about Spotify replaced by one about picking music in the app (text only)',
        array['public.support_bot_replies'], array[]::text[])
on conflict (migration_id) do nothing;
