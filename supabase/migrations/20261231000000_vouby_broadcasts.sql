-- migration-id: 20261231000000_vouby_broadcasts
-- description: Dashboard-to-Vouby-chat broadcasts. An admin (staff with two-step verification) writes a message with a
--   category, an optional image and an optional https link button, picks an audience (all / free / Trial and Fast-Track /
--   one user) and sends it now or at a chosen time. Each person gets a receipt row (delivered, opened, link clicked) and
--   reads the message in their read-only Vouby chat. A popup is optional and reuses the existing push path.
-- tables: public.vouby_broadcasts, public.vouby_broadcast_receipts (new). public.user_notifications gets new rows only
--   (kind 'vouby', only when the admin chose a popup). Storage: new private bucket vouby_broadcasts.
-- columns-added: none on existing tables
-- backward-compat: Additive only. No existing table, function, policy or bucket is touched. Older app versions never call
--   the new functions; with a popup they show the row in their notification list like any other notification.
-- recovery: Additive, so no data to restore. To undo: select cron.unschedule('vouby-release-broadcasts'); drop the functions
--   mod_vouby_send, mod_vouby_cancel, mod_list_vouby_broadcasts, my_vouby_broadcasts, vouby_broadcast_mark, vouby_release,
--   service_release_vouby_broadcasts; drop tables public.vouby_broadcast_receipts, public.vouby_broadcasts; delete the
--   bucket vouby_broadcasts. Nothing else depends on them.
-- user-data: none (a broadcast is content written by staff; receipts only record that a person received/opened/clicked it).
-- =============================================================================

create table if not exists public.vouby_broadcasts (
  id          uuid primary key default gen_random_uuid(),
  sent_by     uuid references auth.users (id) on delete set null,
  category    text not null check (category in ('announcement', 'update', 'offer', 'safety', 'event')),
  title       text not null check (char_length(title) between 1 and 60),
  body        text not null check (char_length(body) between 1 and 500),
  image_path  text check (image_path is null or image_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$'),
  link_label  text check (link_label is null or char_length(link_label) between 1 and 24),
  link_url    text check (link_url is null or (link_url ~* '^https://[^\s/$.?#][^\s]*$' and char_length(link_url) <= 500)),
  link_style  text not null default 'solid' check (link_style in ('solid', 'outline')),
  audience    text not null check (audience in ('all', 'free', 'plan', 'user')),
  target_user uuid,
  popup       boolean not null default true,
  is_test     boolean not null default false,
  release_at  timestamptz not null default now(),
  released_at timestamptz,
  recipients  int not null default 0,
  created_at  timestamptz not null default now(),
  check ((link_label is null) = (link_url is null))
);
create index if not exists vouby_broadcasts_due_idx on public.vouby_broadcasts (release_at) where released_at is null;
alter table public.vouby_broadcasts enable row level security;   -- no policies: only the functions below touch it
revoke all on public.vouby_broadcasts from anon, authenticated;

create table if not exists public.vouby_broadcast_receipts (
  broadcast_id uuid not null references public.vouby_broadcasts (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  delivered_at timestamptz not null default now(),
  opened_at    timestamptz,
  clicked_at   timestamptz,
  primary key (broadcast_id, user_id)
);
create index if not exists vouby_broadcast_receipts_user_idx on public.vouby_broadcast_receipts (user_id, delivered_at desc);
alter table public.vouby_broadcast_receipts enable row level security;
revoke all on public.vouby_broadcast_receipts from anon, authenticated;

-- Private bucket for the images (5 MB, photos only). Admins upload; a person can read only the image of a broadcast
-- they received.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('vouby_broadcasts', 'vouby_broadcasts', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists vouby_broadcasts_admin_write on storage.objects;
create policy vouby_broadcasts_admin_write on storage.objects for insert to authenticated
  with check (bucket_id = 'vouby_broadcasts' and public.is_staff('admin'));
drop policy if exists vouby_broadcasts_admin_read on storage.objects;
create policy vouby_broadcasts_admin_read on storage.objects for select to authenticated
  using (bucket_id = 'vouby_broadcasts' and public.is_staff('admin'));
-- Policy helper: runs with the owner's rights so storage queries by other roles never need table privileges.
create or replace function public.vouby_image_visible(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.vouby_broadcasts b
      join public.vouby_broadcast_receipts r on r.broadcast_id = b.id
     where b.image_path = p_name and r.user_id = auth.uid());
$$;
revoke all on function public.vouby_image_visible(text) from public, anon;
grant execute on function public.vouby_image_visible(text) to authenticated;
drop policy if exists vouby_broadcasts_recipient_read on storage.objects;
create policy vouby_broadcasts_recipient_read on storage.objects for select to authenticated
  using (bucket_id = 'vouby_broadcasts' and public.vouby_image_visible(name));

-- Delivers a broadcast: one receipt per person in the audience, a popup row only for people who just got it, once.
-- Internal: no direct grants.
create or replace function public.vouby_release(p_id uuid)
returns int language plpgsql security definer set search_path = public as $$
declare b public.vouby_broadcasts; v_n int;
begin
  update public.vouby_broadcasts set released_at = now() where id = p_id and released_at is null returning * into b;
  if not found then return 0; end if;
  with ins as (
    insert into public.vouby_broadcast_receipts (broadcast_id, user_id)
    select b.id, a.user_id from public.push_audience_users(b.audience, b.target_user) a
    on conflict do nothing returning user_id
  ), pop as (
    insert into public.user_notifications (user_id, kind, title, body)
    select i.user_id, 'vouby', b.title, left(b.body, 240) from ins i where b.popup
    returning 1
  )
  select count(*) into v_n from ins;
  update public.vouby_broadcasts set recipients = v_n where id = p_id;
  return v_n;
end $$;
revoke all on function public.vouby_release(uuid) from public, anon, authenticated;

-- Admin only (with two-step verification). Validates everything again on the server, then sends now or at p_when.
create or replace function public.mod_vouby_send(
  p_category text, p_title text, p_body text, p_image_path text, p_link_label text, p_link_url text, p_link_style text,
  p_audience text, p_phone text default null, p_popup boolean default true, p_when timestamptz default null, p_test boolean default false)
returns table (broadcast_id uuid, recipients int, scheduled boolean) language plpgsql security definer set search_path = public as $$
declare v_user uuid; v_id uuid; v_n int := 0; v_digits text; v_at timestamptz := now(); v_sched boolean := false; v_aud text := p_audience;
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  p_title := btrim(coalesce(p_title, '')); p_body := btrim(coalesce(p_body, ''));
  p_link_label := nullif(btrim(coalesce(p_link_label, '')), ''); p_link_url := nullif(btrim(coalesce(p_link_url, '')), '');
  p_image_path := nullif(btrim(coalesce(p_image_path, '')), '');
  if p_category not in ('announcement', 'update', 'offer', 'safety', 'event') then raise exception 'Unknown category' using errcode = '22023'; end if;
  if char_length(p_title) not between 1 and 60 then raise exception 'Title must be 1-60 characters' using errcode = '22023'; end if;
  if char_length(p_body) not between 1 and 500 then raise exception 'Message must be 1-500 characters' using errcode = '22023'; end if;
  if (p_link_label is null) <> (p_link_url is null) then raise exception 'A link needs both a label and a URL' using errcode = '22023'; end if;
  if p_link_label is not null and char_length(p_link_label) > 24 then raise exception 'Button label is at most 24 characters' using errcode = '22023'; end if;
  if p_link_url is not null and not (p_link_url ~* '^https://[^\s/$.?#][^\s]*$' and char_length(p_link_url) <= 500) then
    raise exception 'The link must start with https://' using errcode = '22023';
  end if;
  if coalesce(p_link_style, 'solid') not in ('solid', 'outline') then raise exception 'Unknown button style' using errcode = '22023'; end if;
  if p_image_path is not null and not exists (select 1 from storage.objects o where o.bucket_id = 'vouby_broadcasts' and o.name = p_image_path) then
    raise exception 'Upload the image first' using errcode = '22023';
  end if;
  if v_aud not in ('all', 'free', 'plan', 'user') then raise exception 'Unknown audience' using errcode = '22023'; end if;
  perform public.enforce_rate_limit('vouby_send', 30, interval '1 day');

  if p_test then
    v_aud := 'user'; v_user := auth.uid(); p_popup := true;
  elsif v_aud = 'user' then
    v_digits := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
    if char_length(v_digits) < 10 then raise exception 'Enter the user''s mobile number' using errcode = '22023'; end if;
    select u.id into v_user from auth.users u
     where right(regexp_replace(coalesce(to_jsonb(u)->>'phone', ''), '\D', '', 'g'), 10) = right(v_digits, 10) limit 1;
    if v_user is null then raise exception 'No user with that mobile number' using errcode = 'P0002'; end if;
  end if;

  if p_when is not null and not p_test then
    if p_when < now() + interval '1 minute' then raise exception 'Pick a time at least a minute from now' using errcode = '22023'; end if;
    if p_when > now() + interval '60 days' then raise exception 'Pick a time within 60 days' using errcode = '22023'; end if;
    v_at := p_when; v_sched := true;
  end if;

  insert into public.vouby_broadcasts (sent_by, category, title, body, image_path, link_label, link_url, link_style, audience,
                                       target_user, popup, is_test, release_at)
  values (auth.uid(), p_category, p_title, p_body, p_image_path, p_link_label, p_link_url, coalesce(p_link_style, 'solid'), v_aud,
          v_user, coalesce(p_popup, true), p_test, v_at) returning id into v_id;
  if not v_sched then v_n := public.vouby_release(v_id); end if;
  perform public.log_security_event(case when v_sched then 'vouby_broadcast_scheduled' else 'vouby_broadcast_sent' end, 'info',
    jsonb_build_object('broadcast', v_id, 'audience', v_aud, 'recipients', v_n, 'test', p_test, 'category', p_category), auth.uid());
  return query select v_id, v_n, v_sched;
end $$;

-- Admin only: take back a scheduled message that has not gone out yet.
create or replace function public.mod_vouby_cancel(p_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  delete from public.vouby_broadcasts where id = p_id and released_at is null;
  get diagnostics v_n = row_count;
  if v_n > 0 then
    perform public.log_security_event('vouby_broadcast_cancelled', 'info', jsonb_build_object('broadcast', p_id), auth.uid());
  end if;
  return v_n > 0;
end $$;

-- Admin only: recent sends with how many people got, opened and clicked each.
create or replace function public.mod_list_vouby_broadcasts()
returns table (id uuid, category text, title text, audience text, is_test boolean, popup boolean, has_link boolean, release_at timestamptz,
               released_at timestamptz, recipients int, opened int, clicked int, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_staff('admin') then raise exception 'Forbidden' using errcode = '42501'; end if;
  return query
    select b.id, b.category, b.title, b.audience, b.is_test, b.popup, b.link_url is not null, b.release_at, b.released_at, b.recipients,
           (select count(*)::int from public.vouby_broadcast_receipts r where r.broadcast_id = b.id and r.opened_at is not null),
           (select count(*)::int from public.vouby_broadcast_receipts r where r.broadcast_id = b.id and r.clicked_at is not null),
           b.created_at
      from public.vouby_broadcasts b order by b.created_at desc limit 50;
end $$;

-- A person's own broadcasts, newest first (optionally only those delivered after p_since).
create or replace function public.my_vouby_broadcasts(p_since timestamptz default null)
returns table (id uuid, category text, title text, body text, image_path text, link_label text, link_url text, link_style text,
               delivered_at timestamptz, opened_at timestamptz, clicked_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  return query
    select b.id, b.category, b.title, b.body, b.image_path, b.link_label, b.link_url, b.link_style, r.delivered_at, r.opened_at, r.clicked_at
      from public.vouby_broadcast_receipts r join public.vouby_broadcasts b on b.id = r.broadcast_id
     where r.user_id = auth.uid() and (p_since is null or r.delivered_at > p_since)
     order by r.delivered_at desc limit 100;
end $$;

-- A person marks their own copy as opened or the link as clicked. Only the first time counts.
create or replace function public.vouby_broadcast_mark(p_id uuid, p_what text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  if p_what not in ('open', 'click') then raise exception 'Unknown action' using errcode = '22023'; end if;
  perform public.enforce_rate_limit('vouby_mark', 600, interval '1 day');
  update public.vouby_broadcast_receipts
     set opened_at = coalesce(opened_at, now()), clicked_at = case when p_what = 'click' then coalesce(clicked_at, now()) else clicked_at end
   where broadcast_id = p_id and user_id = auth.uid();
end $$;

-- Scheduler: every minute, send what is due. Idempotent (vouby_release only acts once per broadcast).
create or replace function public.service_release_vouby_broadcasts()
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_total int := 0;
begin
  for r in select id from public.vouby_broadcasts where released_at is null and release_at <= now() order by release_at limit 20 loop
    v_total := v_total + public.vouby_release(r.id);
  end loop;
  return v_total;
end $$;
revoke all on function public.service_release_vouby_broadcasts() from public, anon, authenticated;

do $$ begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'vouby-release-broadcasts';
  perform cron.schedule('vouby-release-broadcasts', '* * * * *', 'select public.service_release_vouby_broadcasts()');
exception when others then
  raise notice 'pg_cron not available, scheduled broadcast job not created: %', sqlerrm;
end $$;

revoke all on function public.mod_vouby_send(text, text, text, text, text, text, text, text, text, boolean, timestamptz, boolean),
  public.mod_vouby_cancel(uuid), public.mod_list_vouby_broadcasts(), public.my_vouby_broadcasts(timestamptz),
  public.vouby_broadcast_mark(uuid, text) from public, anon;
grant execute on function public.mod_vouby_send(text, text, text, text, text, text, text, text, text, boolean, timestamptz, boolean),
  public.mod_vouby_cancel(uuid), public.mod_list_vouby_broadcasts(), public.my_vouby_broadcasts(timestamptz),
  public.vouby_broadcast_mark(uuid, text) to authenticated;

insert into public.schema_change_log (migration_id, description, tables, columns_added)
values ('20261231000000_vouby_broadcasts',
        'Vouby broadcasts: admin messages to the Vouby chat (category, image, link button, audience, schedule) with per-person receipts',
        array['public.vouby_broadcasts', 'public.vouby_broadcast_receipts', 'public.user_notifications'], array[]::text[])
on conflict (migration_id) do nothing;
