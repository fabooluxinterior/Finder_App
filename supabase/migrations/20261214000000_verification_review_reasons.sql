-- migration-id: 20261214000000_verification_review_reasons
-- description: Staff review of a selfie has three outcomes: Verify, Decline and Re-verify. The reviewer types the reason
--   as free text while checking; it is required for Decline and Re-verify. Decline and Re-verify notify the person (the
--   notification list and push, through the existing trigger) with that text, and the app's verification window shows
--   it. The old two-way function mod_review_verification keeps working for older dashboards.
-- tables: public.verification_requests (columns added)
-- columns-added: verification_requests.decision, verification_requests.review_reason
-- backward-compat: Additive. mod_review_verification(uuid, boolean) is unchanged; requests reviewed before this have no
--   decision and no reason, and the app shows its generic message for them.
-- recovery: drop function public.mod_review_verification_v2(uuid, text, text), public.my_verification_notice();
--   the two nullable columns can be ignored by older code.
-- user-data: none changed.
-- =============================================================================

alter table public.verification_requests add column if not exists decision text;
alter table public.verification_requests add column if not exists review_reason text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'verification_decision_check') then
    alter table public.verification_requests add constraint verification_decision_check
      check (decision is null or decision in ('verify', 'decline', 'reverify'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'verification_reason_len') then
    alter table public.verification_requests add constraint verification_reason_len
      check (review_reason is null or char_length(review_reason) <= 500);
  end if;
end $$;

-- Verify / Decline / Re-verify. The reason is typed by the reviewer; Decline and Re-verify need one.
create or replace function public.mod_review_verification_v2(p_request uuid, p_decision text, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v public.verification_requests; r text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not public.is_staff('moderator') then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_decision is null or p_decision not in ('verify', 'decline', 'reverify') then
    raise exception 'Choose Verify, Decline or Re-verify' using errcode = '22023';
  end if;
  if p_decision in ('decline', 'reverify') and (r is null or char_length(r) < 3) then
    raise exception 'Write a reason for the person' using errcode = '22023';
  end if;
  if r is not null and char_length(r) > 500 then raise exception 'The reason is too long (500 characters)' using errcode = '22023'; end if;

  update public.verification_requests
     set status = case when p_decision = 'verify' then 'approved' else 'rejected' end,
         decision = p_decision, review_reason = r, reviewed_by = auth.uid(), reviewed_at = now()
   where id = p_request and status = 'pending'
   returning * into v;
  if not found then raise exception 'Not pending' using errcode = 'P0002'; end if;

  if p_decision = 'verify' then update public.profiles set is_verified = true where id = v.user_id; end if;
  if p_decision = 'decline' then
    insert into public.user_notifications (user_id, kind, title, body)
    values (v.user_id, 'verification_declined', 'Verification declined', r);
  elsif p_decision = 'reverify' then
    insert into public.user_notifications (user_id, kind, title, body)
    values (v.user_id, 'verification_reverify', 'Please verify again', r);
  end if;
  insert into public.access_audit_log (actor_id, action, target_type, target_id, reason)
  values (auth.uid(), p_decision || '_verification', 'verification', p_request::text, r);
end $$;

-- What the person sees in the verification window after a review that was not an approval.
create or replace function public.my_verification_notice()
returns table (decision text, reason text) language sql stable security definer set search_path = public as $$
  select v.decision, v.review_reason from public.verification_requests v
   where v.user_id = auth.uid() and v.status = 'rejected'
     and not coalesce((select p.is_verified from public.profiles p where p.id = auth.uid()), false)
   order by v.created_at desc limit 1;
$$;

revoke all on function public.mod_review_verification_v2(uuid, text, text), public.my_verification_notice() from public, anon;
grant execute on function public.mod_review_verification_v2(uuid, text, text), public.my_verification_notice() to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261214000000_verification_review_reasons', 'Verify / Decline / Re-verify with a typed reason and a notification to the person',
        array['public.verification_requests'], array['verification_requests.decision', 'verification_requests.review_reason'])
on conflict (migration_id) do nothing;
