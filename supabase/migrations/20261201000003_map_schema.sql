-- Map layer: PostGIS nodes, crowd reports, submission RPC and GeoJSON API.

create extension if not exists postgis with schema extensions;

insert into am_setting (key, value) values
  ('match_radius_m', '30'),          -- a report within this distance joins an existing node
  ('max_report_distance_m', '150'),  -- reporter must be this close to the place
  ('max_location_accuracy_m', '100'),
  ('max_reports_per_hour', '30')
on conflict (key) do nothing;

create table if not exists am_node (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 120),
  category text not null default 'other'
    check (category in ('hospital', 'clinic', 'pharmacy', 'dental', 'laboratory', 'other')),
  geom extensions.geography(Point, 4326) not null,
  -- 'dataset' = imported reference data (existing dataset), 'crowd' = created by a report
  source text not null check (source in ('dataset', 'crowd')),
  -- crowd nodes stay 'pending' until the verification worker publishes them
  status text not null check (status in ('pending', 'published')),
  rating int check (rating between 0 and 100),
  rating_band text references am_rating_band (id),
  feature_scores jsonb not null default '{}'::jsonb,  -- {feature_type: score}
  consensus jsonb not null default '{}'::jsonb,       -- {feature_type: {param: value}}
  verification jsonb not null default '{}'::jsonb,    -- last worker verdict, for transparency
  reporter_count int not null default 0,
  created_at timestamptz not null default now(),
  verified_at timestamptz
);
create index if not exists am_node_geom_idx on am_node using gist (geom);
create index if not exists am_node_status_idx on am_node (status);

create table if not exists am_report (
  id uuid primary key default gen_random_uuid(),
  node_id uuid not null references am_node (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  feature_type text not null references am_feature_type (key),
  params jsonb not null,
  score int,
  -- device position at submit time only (no continuous tracking); the worker
  -- clears it once the report is processed
  submitted_from extensions.geography(Point, 4326),
  location_accuracy_m numeric,
  distance_m numeric,
  status text not null check (status in ('accepted', 'flagged')),
  flag_reason text,
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  -- one current report per person, place and feature: resubmitting replaces it
  unique (node_id, user_id, feature_type)
);
create index if not exists am_report_unprocessed_idx on am_report (node_id) where processed_at is null;
create index if not exists am_report_user_time_idx on am_report (user_id, created_at);

-- Row level security: clients read through policies and write only via RPC.
alter table am_node enable row level security;
alter table am_report enable row level security;
alter table am_feature_type enable row level security;
alter table am_parameter enable row level security;
alter table am_rating_band enable row level security;
alter table am_setting enable row level security;

drop policy if exists "published nodes are public" on am_node;
create policy "published nodes are public" on am_node
  for select using (status = 'published');

drop policy if exists "reporters see their own reports" on am_report;
create policy "reporters see their own reports" on am_report
  for select to authenticated using (user_id = auth.uid());

drop policy if exists "ontology is public" on am_feature_type;
create policy "ontology is public" on am_feature_type for select using (true);
drop policy if exists "ontology parameters are public" on am_parameter;
create policy "ontology parameters are public" on am_parameter for select using (true);
drop policy if exists "bands are public" on am_rating_band;
create policy "bands are public" on am_rating_band for select using (true);
drop policy if exists "settings are public" on am_setting;
create policy "settings are public" on am_setting for select using (true);

-- Submit one feature report for a place. Either p_node_id (existing place) or
-- a name + pin position (new place) is given. Sanitizes, scores, checks the
-- reporter's distance and attaches the report to the nearest node.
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
  p_accuracy_m double precision default null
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
begin
  if uid is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if (select count(*) from am_report
      where user_id = uid and created_at > now() - interval '1 hour')
     >= am_setting_num('max_reports_per_hour') then
    raise exception 'Too many reports, try again later' using errcode = '54000';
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
    submitted_from, location_accuracy_m, distance_m, status, flag_reason)
  values (node.id, uid, p_feature, clean, rep_score, device, p_accuracy_m, dist,
    case when flag is null then 'accepted' else 'flagged' end, flag)
  on conflict (node_id, user_id, feature_type) do update set
    params = excluded.params,
    score = excluded.score,
    submitted_from = excluded.submitted_from,
    location_accuracy_m = excluded.location_accuracy_m,
    distance_m = excluded.distance_m,
    status = excluded.status,
    flag_reason = excluded.flag_reason,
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
    'distance_m', dist
  );
end;
$$;

-- GeoJSON FeatureCollection of the places in a bounding box: published
-- places for everyone, plus pending places the caller reported.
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
        'verified_at', n.verified_at
      )
    )), '[]'::jsonb)
  )
  from am_node n
  where n.geom::geometry && st_makeenvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326)
    and (n.status = 'published'
         or exists (select 1 from am_report r where r.node_id = n.id and r.user_id = auth.uid()));
$$;

revoke all on function am_submit_report from public, anon;
grant execute on function am_submit_report to authenticated;
grant execute on function am_nodes_geojson to anon, authenticated;
