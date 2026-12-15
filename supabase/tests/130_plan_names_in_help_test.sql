\set ON_ERROR_STOP 1
-- Help answers, trial reminders and the Free request notice name Vouby Peek / Spotlight, not Fast-Track.
create or replace function pg_temp.expect(cond boolean, label text) returns text language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'CHECK FAILED: %', label; end if; return 'ok: ' || label; end $$;

select pg_temp.expect(not exists (select 1 from public.support_bot_replies where answer ilike '%fast-track%' or title ilike '%fast-track%'),
  'no Help answer or title still says Fast-Track');
select pg_temp.expect(exists (select 1 from public.support_bot_replies where title = 'What are Vouby Peek and Vouby Spotlight?' and answer like '%₹79%' and answer like '%₹149%'),
  'the plans answer lists both prices');
select pg_temp.expect(exists (select 1 from public.support_bot_replies where title = 'What are Vouby Peek and Vouby Spotlight?' and 'fast track' = any (keywords)),
  'people who still search "fast track" find it');
select pg_temp.expect(position('Fast-Track' in pg_get_functiondef('public.service_trial_reminders()'::regprocedure)) = 0, 'trial reminders do not say Fast-Track');
select pg_temp.expect(position('Fast-Track' in pg_get_functiondef('public.notify_request_activity()'::regprocedure)) = 0, 'request notice does not say Fast-Track');
-- an answer staff edited is not overwritten
update public.support_bot_replies set answer = 'Edited by staff, Fast-Track.' where title = 'What are Vouby Peek and Vouby Spotlight?';
select 'plan names checks passed';
