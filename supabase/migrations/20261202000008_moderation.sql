-- Moderation: people (not only the worker) check what the crowd sends.
--
-- * Moderators are listed in am_moderator. Only someone with database access
--   can add one (see README); the app cannot grant the role.
-- * A photo is public only when the worker verified its report
--   (photos_public) AND a moderator approved it (photo_review = 'approved').
-- * Moderators can accept a flagged report (e.g. GPS was poor but the data is
--   right) or reject any report. Either way the worker re-checks the place.
-- * Every decision is written to am_moderation_log with what was decided on.
-- * Decisions name the report version the moderator saw; a report changed
--   since then must be reloaded. Nobody reviews their own reports.
-- No PostGIS or Storage needed here, so it also loads on plain Postgres for
-- the local tests; the public read rules that need them are in 000009.

create table if not exists am_moderator (
  user_id uuid primary key,
  note text,
  created_at timestamptz not null default now()
);
alter table am_moderator enable row level security;  -- no policies: functions only

alter table am_report
  add column if not exists photo_review text not null default 'pending',
  add column if not exists reviewed_by uuid,
  add column if not exists reviewed_at timestamptz,
  add column if not exists review_note text,
  add column if not exists photos_reviewed_by uuid,
  add column if not exists photos_reviewed_at timestamptz;

do $$ begin
  alter table am_report drop constraint if exists am_report_photo_review_check;
  alter table am_report add constraint am_report_photo_review_check
    check (photo_review in ('pending', 'approved', 'hidden'));
  alter table am_report drop constraint if exists am_report_status_check;
  alter table am_report add constraint am_report_status_check
    check (status in ('accepted', 'flagged', 'rejected'));
end $$;

create table if not exists am_moderation_log (
  id bigint generated always as identity primary key,
  moderator uuid not null,
  report_id uuid not null,
  action text not null,
  note text,
  params jsonb,      -- what the moderator saw when deciding
  photos text[],
  created_at timestamptz not null default now()
);
alter table am_moderation_log enable row level security;  -- functions only

-- Guard on every report write:
-- * a photo name can belong to one report only (hiding it must really hide it);
-- * a resubmission (am_submit_report resets created_at) is new content, so
--   earlier reviews no longer apply: photos go back to review, and a report a
--   moderator rejected comes back flagged instead of silently accepted.
create or replace function am_report_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if cardinality(new.photos) > 0 and exists (
    select 1 from am_report o
    where o.id <> new.id and o.photos && new.photos
  ) then
    raise exception 'A photo can only be used in one report' using errcode = '22023';
  end if;

  if tg_op = 'UPDATE' and new.created_at is distinct from old.created_at then
    new.photo_review := 'pending';
    new.photos_reviewed_by := null;
    new.photos_reviewed_at := null;
    new.reviewed_by := null;
    new.reviewed_at := null;
    if old.status = 'rejected' then
      new.status := 'flagged';
      new.flag_reason := 'resubmitted_after_rejection';
    end if;
  elsif tg_op = 'UPDATE' and new.photos is distinct from old.photos then
    new.photo_review := 'pending';
  end if;
  return new;
end;
$$;
drop trigger if exists am_report_photos_changed on am_report;
drop function if exists am_report_photos_changed();
drop trigger if exists am_report_guard on am_report;
create trigger am_report_guard
  before insert or update on am_report
  for each row execute function am_report_guard();

create or replace function am_is_moderator()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from am_moderator m where m.user_id = auth.uid())
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false);
$$;
revoke all on function am_is_moderator from public;
grant execute on function am_is_moderator to authenticated;

create or replace function am_require_moderator()
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not am_is_moderator() then
    raise exception 'Moderators only' using errcode = '42501';
  end if;
end;
$$;
revoke all on function am_require_moderator from public, anon, authenticated;

-- What waits for a person: photos to review, flagged reports, and places
-- whose reports disagree. Newest first, 50 of each.
create or replace function am_mod_queue()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_photos jsonb;
  v_flagged jsonb;
  v_disputed jsonb;
begin
  perform am_require_moderator();

  select coalesce(jsonb_agg(x order by x ->> 'created_at' desc), '[]'::jsonb) into v_photos
  from (
    select jsonb_build_object(
      'report_id', r.id, 'node_id', n.id, 'node_name', n.name,
      'feature_type', r.feature_type, 'params', r.params, 'status', r.status,
      'photos', to_jsonb(r.photos), 'created_at', r.created_at,
      'own', r.user_id = auth.uid()) as x
    from am_report r join am_node n on n.id = r.node_id
    where cardinality(r.photos) > 0 and r.photo_review = 'pending' and r.status <> 'rejected'
    order by r.created_at desc
    limit 50
  ) q;

  select coalesce(jsonb_agg(x order by x ->> 'created_at' desc), '[]'::jsonb) into v_flagged
  from (
    select jsonb_build_object(
      'report_id', r.id, 'node_id', n.id, 'node_name', n.name,
      'feature_type', r.feature_type, 'params', r.params,
      'flag_reason', r.flag_reason, 'distance_m', r.distance_m,
      'location_accuracy_m', r.location_accuracy_m,
      'photos', to_jsonb(r.photos), 'created_at', r.created_at,
      'own', r.user_id = auth.uid()) as x
    from am_report r join am_node n on n.id = r.node_id
    where r.status = 'flagged' and r.reviewed_at is null
    order by r.created_at desc
    limit 50
  ) q;

  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_disputed
  from (
    select jsonb_build_object(
      'node_id', n.id, 'node_name', n.name, 'status', n.status,
      'reporters', n.reporter_count, 'issues', n.verification -> 'issues',
      'checked_at', n.verification ->> 'checked_at') as x
    from am_node n
    where n.verification -> 'issues' is not null
      and n.verification -> 'issues' <> '{}'::jsonb
    order by n.verification ->> 'checked_at' desc
    limit 50
  ) q;

  return jsonb_build_object('photos', v_photos, 'flagged', v_flagged, 'disputed', v_disputed);
end;
$$;

-- Shared checks for a decision on one report. p_seen_at is the report's
-- created_at as shown in the queue: if the reporter resubmitted since, the
-- moderator has not seen the current content and must reload.
create or replace function am_mod_lock_report(p_report_id uuid, p_seen_at timestamptz)
returns am_report
language plpgsql
security definer
set search_path = public
as $$
declare
  v_r am_report;
begin
  perform am_require_moderator();
  select * into v_r from am_report r where r.id = p_report_id for update;
  if not found then
    raise exception 'Report not found' using errcode = 'P0002';
  end if;
  if v_r.created_at is distinct from p_seen_at then
    raise exception 'This report changed since you opened it. Reload the queue.' using errcode = '40001';
  end if;
  if v_r.user_id = auth.uid() then
    raise exception 'You cannot review your own report' using errcode = '42501';
  end if;
  return v_r;
end;
$$;
revoke all on function am_mod_lock_report from public, anon, authenticated;

-- Approve or hide the photos of one report.
create or replace function am_mod_review_photos(
  p_report_id uuid, p_seen_at timestamptz, p_decision text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_r am_report;
begin
  v_r := am_mod_lock_report(p_report_id, p_seen_at);
  if p_decision not in ('approved', 'hidden') then
    raise exception 'Decision must be approved or hidden' using errcode = '22023';
  end if;
  if cardinality(v_r.photos) = 0 then
    raise exception 'This report has no photos' using errcode = '22023';
  end if;
  update am_report r set
    photo_review = p_decision,
    photos_reviewed_by = auth.uid(),
    photos_reviewed_at = now(),
    review_note = coalesce(p_note, r.review_note)
  where r.id = p_report_id;
  insert into am_moderation_log (moderator, report_id, action, note, params, photos)
  values (auth.uid(), p_report_id, 'photos_' || p_decision, p_note, v_r.params, v_r.photos);
end;
$$;

-- Accept (counts toward verification) or reject (never counts) a report.
-- The place is re-checked by the worker on its next run.
create or replace function am_mod_review_report(
  p_report_id uuid, p_seen_at timestamptz, p_decision text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_r am_report;
begin
  v_r := am_mod_lock_report(p_report_id, p_seen_at);
  if p_decision not in ('accepted', 'rejected') then
    raise exception 'Decision must be accepted or rejected' using errcode = '22023';
  end if;
  if p_decision = 'rejected' and nullif(trim(p_note), '') is null then
    raise exception 'Say why the report is rejected' using errcode = '22023';
  end if;
  update am_report r set
    status = p_decision,
    photos_public = case when p_decision = 'rejected' then false else r.photos_public end,
    reviewed_by = auth.uid(),
    reviewed_at = now(),
    review_note = coalesce(p_note, r.review_note),
    processed_at = null
  where r.id = p_report_id;
  insert into am_moderation_log (moderator, report_id, action, note, params, photos)
  values (auth.uid(), p_report_id, 'report_' || p_decision, p_note, v_r.params, v_r.photos);
end;
$$;

-- earlier draft signatures, if present
drop function if exists am_mod_review_photos(uuid, text, text);
drop function if exists am_mod_review_report(uuid, text, text);

revoke all on function am_mod_queue from public, anon;
revoke all on function am_mod_review_photos from public, anon;
revoke all on function am_mod_review_report from public, anon;
grant execute on function am_mod_queue to authenticated;
grant execute on function am_mod_review_photos to authenticated;
grant execute on function am_mod_review_report to authenticated;

-- Public photo rule now also needs the moderator's approval.
create or replace function am_photo_is_public(p_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from am_report r
    join am_node n on n.id = r.node_id
    where r.photos @> array[p_name]
      and r.photos_public
      and r.photo_review = 'approved'
      and r.status = 'accepted'
      and n.status = 'published'
  );
$$;
