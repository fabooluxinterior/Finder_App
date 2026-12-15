-- migration-id: 20270103000000_plan_names_in_help
-- description: Fast-Track is now sold as two plans, Vouby Peek and Vouby Spotlight. This updates the words people read:
--   the four Help Center answers that name Fast-Track, the trial reminder notices and the "new request" notice for Free
--   accounts. Text only: no table, column, signature or entitlement changes.
-- tables: public.support_bot_replies (4 default answers reworded; a row is changed only while its text is still exactly
--   the original default, so anything staff edited in the dashboard is left alone); functions
--   public.service_trial_reminders() and public.notify_request_activity() replaced with identical signatures.
-- columns-added: none
-- backward-compat: Additive in effect. The has_fast_track() function, the fast_track entitlement and every RPC keep their
--   names and behaviour, so older app versions and existing subscribers are unaffected. Notices already sent keep their text.
-- recovery: Restore the old wording from 20261209000000_support_system.sql (the four answers),
--   20261115000000_trial_support_safety.sql (service_trial_reminders) and 20261126000000_activity_notifications.sql
--   (notify_request_activity). No user data is read or changed.
-- user-data: none changed
-- =============================================================================

-- Help Center answers (exact-match on the original default text, one narrow row each).
update public.support_bot_replies
   set answer = 'Send a request from someone’s profile or Discover. When they accept, you are connected and chat opens. You can see who requested you in Requests. Sending and answering requests is part of Vouby Peek and Vouby Spotlight (included during your free trial).'
 where category = 'discovery' and title = 'How do matches and requests work?'
   and answer = 'Send a request from someone’s profile or Discover. When they accept, you are connected and chat opens. You can see who requested you in Requests. Sending and answering requests is part of Fast-Track (included during your free trial).';

update public.support_bot_replies
   set answer = 'You can message once a request is accepted, and messaging is part of Vouby Peek and Vouby Spotlight (included in your free trial). If your plan or trial has ended, you can still read your chats but need a plan to send. Check your connection too.'
 where category = 'chat' and title = 'Why can’t I send messages?'
   and answer = 'You can message once a request is accepted, and messaging is part of Fast-Track (included in your free trial). If your plan or trial has ended, you can still read your chats but need Fast-Track to send. Check your connection too.';

update public.support_bot_replies
   set title = 'What are Vouby Peek and Vouby Spotlight?',
       keywords = array['fast track','fast-track','peek','spotlight','premium','price','cost','plan','plans','subscription','subscribe'],
       answer = 'Vouby Peek is ₹79 a month: unlimited swipes, 15 rewinds a month, your full likes list, who viewed you in the last 24 hours with one-tap Send Request, 2 District Spotlights a month and 2 intro notes a week. Vouby Spotlight is ₹149 a month and includes everything in Peek, plus 30 rewinds, everyone who ever viewed you with how many times, 4 Spotlights, 10 notes a week and Incognito. New accounts get a free 7-day trial of Peek features, and nothing is charged automatically.'
 where category = 'subscription' and title = 'What is Fast-Track and how much is it?'
   and answer = 'Fast-Track lets you send and answer requests and chat. It is ₹79 a month. New accounts get a free 7-day trial, and nothing is charged automatically.';

-- Trial reminders: same logic as before, new plan name.
create or replace function public.service_trial_reminders()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_24 int; v_end int;
begin
  with due as (
    update public.user_trials t set reminded_24h_at = now()
     where t.reminded_24h_at is null and t.ends_at > now() and t.ends_at - now() <= interval '24 hours'
       and not public.is_premium(t.user_id)
    returning t.user_id, t.ends_at)
  insert into public.user_notifications (user_id, kind, title, body)
  select user_id, 'trial_24h', 'Your free trial ends in 24 hours',
         'Keep chatting with Vouby Peek for ₹79/month. Nothing is charged automatically; your chats stay safe either way.'
    from due;
  get diagnostics v_24 = row_count;
  with ended as (
    update public.user_trials t set expired_notified_at = now()
     where t.expired_notified_at is null and t.ends_at <= now() and not public.is_premium(t.user_id)
    returning t.user_id)
  insert into public.user_notifications (user_id, kind, title, body)
  select user_id, 'trial_ended', 'Your free trial has ended',
         'Your matches and messages are kept. Get Vouby Peek (₹79/month) to see requests and chat again.'
    from ended;
  get diagnostics v_end = row_count;
  return jsonb_build_object('reminded_24h', v_24, 'ended', v_end);
end $$;

-- New-request notice for Free accounts: same logic as before, new plan name.
create or replace function public.notify_request_activity()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  begin
    if tg_op = 'INSERT' and new.action = 'follow_requested' then
      if public.is_blocked(new.sender_id, new.receiver_id) then return new; end if;
      select nullif(split_part(full_name, ' ', 1), '') into v_name from public.profiles where id = new.sender_id;
      if public.has_fast_track(new.receiver_id) then
        insert into public.user_notifications (user_id, kind, title, body)
        values (new.receiver_id, 'request', coalesce(v_name, 'Someone') || ' sent you a request',
                'Open Requests to accept or decline.');
      else
        -- Free plan: the server never reveals who asked.
        insert into public.user_notifications (user_id, kind, title, body)
        values (new.receiver_id, 'request', 'You have a new request',
                'Someone sent you a request. Vouby Peek shows you who.');
      end if;
    elsif tg_op = 'UPDATE' and old.action = 'follow_requested' and new.action = 'accepted' then
      select nullif(split_part(full_name, ' ', 1), '') into v_name from public.profiles where id = new.receiver_id;
      insert into public.user_notifications (user_id, kind, title, body)
      values (new.sender_id, 'match', 'You''re connected with ' || coalesce(v_name, 'a new person'),
              'Say hello: your chat is open.');
    end if;
  exception when others then
    null; -- a notice must never make a request fail
  end;
  return new;
end $$;
revoke all on function public.notify_request_activity() from public, anon, authenticated;
revoke all on function public.service_trial_reminders() from public, anon, authenticated;
grant execute on function public.service_trial_reminders() to service_role;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20270103000000_plan_names_in_help',
        'Help answers, trial reminders and the Free new-request notice name Vouby Peek / Vouby Spotlight instead of Fast-Track',
        array['public.support_bot_replies'],
        array[]::text[])
on conflict (migration_id) do nothing;
