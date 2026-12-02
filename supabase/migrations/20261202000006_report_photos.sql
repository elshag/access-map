-- Photo evidence for reports.
--
-- A report may carry up to 3 photos. The app strips GPS/EXIF on the device,
-- uploads each photo to the private 'report-photos' bucket as <random>.jpg
-- and passes the names to am_submit_report.
--
-- Rules (see the security review in the PR):
-- * Names are random and carry no user id, so the photo list of a place does
--   not link one person's reports together. Ownership is storage's owner_id.
-- * Clients can neither delete nor overwrite objects. A published photo
--   therefore can never be swapped for new, unchecked bytes under its name.
-- * A report may only reference the submitter's own uploads.
-- * Others see a photo only after the verification worker has accepted its
--   report on a published place (photos_public). Resubmitting resets that.
-- * At most 20 uploads per person per hour, JPEG only, 5 MB each.

insert into am_setting (key, value) values
  ('max_photos_per_report', '3'),
  ('max_photo_uploads_per_hour', '20')
on conflict (key) do nothing;

alter table am_report
  add column if not exists photos text[] not null default '{}',
  add column if not exists photos_public boolean not null default false;
create index if not exists am_report_photos_idx on am_report using gin (photos);

-- Private bucket: reads go through signed URLs, which the storage API grants
-- only when a select policy below allows it.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('report-photos', 'report-photos', false, 5242880, array['image/jpeg'])
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- True when the photo belongs to a report the worker has verified on a
-- published place. Security definer so the check can see every report while
-- the caller's own RLS on am_report would hide other people's rows.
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
      and r.status = 'accepted'
      and n.status = 'published'
  );
$$;
revoke all on function am_photo_is_public from public;
grant execute on function am_photo_is_public to anon, authenticated;

-- Upload quota for the calling user (abuse of the bucket as free hosting).
create or replace function am_photo_upload_allowed()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select (select count(*) from storage.objects o
          where o.bucket_id = 'report-photos'
            and o.owner_id = auth.uid()::text
            and o.created_at > now() - interval '1 hour')
         < am_setting_num('max_photo_uploads_per_hour');
$$;
revoke all on function am_photo_upload_allowed from public;
grant execute on function am_photo_upload_allowed to authenticated;

-- policies of the first draft of this migration, if present
drop policy if exists "reporters upload photos to their own folder" on storage.objects;
drop policy if exists "reporters delete their own photos" on storage.objects;

drop policy if exists "reporters upload photos" on storage.objects;
create policy "reporters upload photos" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'report-photos'
    and name ~ '^[0-9a-f]{32}\.jpg$'
    and owner_id = auth.uid()::text
    and am_photo_upload_allowed()
  );

drop policy if exists "reporters see their own photos" on storage.objects;
create policy "reporters see their own photos" on storage.objects
  for select to authenticated
  using (bucket_id = 'report-photos' and owner_id = auth.uid()::text);

drop policy if exists "verified photos are public" on storage.objects;
create policy "verified photos are public" on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'report-photos' and am_photo_is_public(name));

-- New signature (adds p_photos), so drop the old one first: an overload would
-- make the PostgREST call ambiguous.
drop function if exists am_submit_report(text, jsonb, double precision, double precision,
  uuid, text, text, double precision, double precision, double precision);

create or replace function am_submit_report(
  p_feature text,
  p_params jsonb,
  p_pin_lat double precision,
  p_pin_lng double precision,
  p_node_id uuid default null,
  p_name text default null,
  p_category text default 'other',
  p_device_lat double precision default null,
  p_device_lng double precision default null,
  p_accuracy_m double precision default null,
  p_photos text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  uid uuid := auth.uid();
  clean jsonb;
  pin geography;
  device geography;
  node am_node;
  dist numeric;
  flag text;
  rep_id uuid;
  rep_score int;
  v_photos text[] := coalesce(p_photos, '{}');
begin
  if uid is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if (select count(*) from am_report
      where user_id = uid and created_at > now() - interval '1 hour')
     >= am_setting_num('max_reports_per_hour') then
    raise exception 'Too many reports, try again later' using errcode = '54000';
  end if;

  -- photos: own uploads only, already in the bucket, no duplicates
  if cardinality(v_photos) > am_setting_num('max_photos_per_report') then
    raise exception 'At most % photos per report', am_setting_num('max_photos_per_report')
      using errcode = '22023';
  end if;
  if cardinality(v_photos) <> (select count(distinct p) from unnest(v_photos) p) then
    raise exception 'The same photo was added twice' using errcode = '22023';
  end if;
  if exists (
    select 1 from unnest(v_photos) p
    where not exists (select 1 from storage.objects o
                      where o.bucket_id = 'report-photos' and o.name = p
                        and o.owner_id = uid::text)
  ) then
    raise exception 'Photo upload not found, try adding it again' using errcode = '22023';
  end if;

  clean := am_sanitize(p_feature, p_params);
  if clean = '{}'::jsonb then
    raise exception 'Fill in at least one measurement' using errcode = '22023';
  end if;
  if p_pin_lat not between -90 and 90 or p_pin_lng not between -180 and 180 then
    raise exception 'Invalid coordinates' using errcode = '22023';
  end if;
  pin := st_setsrid(st_makepoint(p_pin_lng, p_pin_lat), 4326)::geography;

  if p_node_id is not null then
    select * into node from am_node where id = p_node_id;
    if not found then
      raise exception 'Place not found' using errcode = 'P0002';
    end if;
  else
    -- cross-reference with existing places before creating a new one
    select * into node from am_node
    where st_dwithin(geom, pin, am_setting_num('match_radius_m'))
    order by st_distance(geom, pin)
    limit 1;
    if not found then
      if p_name is null or char_length(trim(p_name)) < 2 then
        raise exception 'Name the new place' using errcode = '22023';
      end if;
      insert into am_node (name, category, geom, source, status)
      values (trim(p_name), coalesce(p_category, 'other'), pin, 'crowd', 'pending')
      returning * into node;
    end if;
  end if;

  if p_device_lat is not null and p_device_lng is not null then
    device := st_setsrid(st_makepoint(p_device_lng, p_device_lat), 4326)::geography;
    dist := round(st_distance(device, node.geom)::numeric, 1);
  end if;
  flag := case
    when device is null then 'no_location'
    when p_accuracy_m is not null and p_accuracy_m > am_setting_num('max_location_accuracy_m') then 'low_accuracy'
    when dist > am_setting_num('max_report_distance_m') then 'too_far'
  end;

  rep_score := am_score_feature(p_feature, clean);

  insert into am_report as r (node_id, user_id, feature_type, params, score,
    submitted_from, location_accuracy_m, distance_m, status, flag_reason, photos)
  values (node.id, uid, p_feature, clean, rep_score, device, p_accuracy_m, dist,
    case when flag is null then 'accepted' else 'flagged' end, flag, v_photos)
  on conflict (node_id, user_id, feature_type) do update set
    params = excluded.params,
    score = excluded.score,
    submitted_from = excluded.submitted_from,
    location_accuracy_m = excluded.location_accuracy_m,
    distance_m = excluded.distance_m,
    status = excluded.status,
    flag_reason = excluded.flag_reason,
    photos = excluded.photos,
    -- a changed report must be verified again before its photos show
    photos_public = false,
    created_at = now(),
    processed_at = null
  returning r.id into rep_id;

  return jsonb_build_object(
    'report_id', rep_id,
    'node_id', node.id,
    'node_status', node.status,
    'score', rep_score,
    'status', case when flag is null then 'accepted' else 'flagged' end,
    'flag_reason', flag,
    'distance_m', dist,
    'photo_count', cardinality(v_photos)
  );
end;
$$;

revoke all on function am_submit_report from public, anon;
grant execute on function am_submit_report to authenticated;

-- Same as before plus 'photos': names of verified photos (newest first, at
-- most 12). The app turns them into signed URLs.
create or replace function am_nodes_geojson(
  p_min_lng double precision,
  p_min_lat double precision,
  p_max_lng double precision,
  p_max_lat double precision
)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select jsonb_build_object(
    'type', 'FeatureCollection',
    'features', coalesce(jsonb_agg(jsonb_build_object(
      'type', 'Feature',
      'id', n.id,
      'geometry', st_asgeojson(n.geom::geometry)::jsonb,
      'properties', jsonb_build_object(
        'name', n.name,
        'category', n.category,
        'source', n.source,
        'status', n.status,
        'rating', n.rating,
        'rating_band', n.rating_band,
        'feature_scores', n.feature_scores,
        'consensus', n.consensus,
        'reporter_count', n.reporter_count,
        'verified_at', n.verified_at,
        'photos', coalesce((
          select jsonb_agg(ph.path)
          from (
            select p.path
            from am_report r, unnest(r.photos) as p(path)
            where r.node_id = n.id and r.photos_public and r.status = 'accepted'
              and n.status = 'published'
            order by r.created_at desc
            limit 12
          ) ph
        ), '[]'::jsonb)
      )
    )), '[]'::jsonb)
  )
  from am_node n
  where n.geom::geometry && st_makeenvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326)
    and (n.status = 'published'
         or exists (select 1 from am_report r where r.node_id = n.id and r.user_id = auth.uid()));
$$;

grant execute on function am_nodes_geojson to anon, authenticated;
