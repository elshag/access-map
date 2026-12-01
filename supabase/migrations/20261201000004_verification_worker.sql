-- Automation layer: the verification worker.
--
-- Every 5 minutes (pg_cron) am_run_verification():
--   1. takes every place with unprocessed reports,
--   2. builds a consensus per feature from accepted reports of distinct people
--      (median for numbers, majority for yes/no),
--   3. checks agreement thresholds and the minimum number of reporters,
--   4. scores the consensus with the ontology and publishes the place,
--   5. clears the stored submit-time location of processed reports.

insert into am_setting (key, value) values
  ('verify_min_reporters', '3'),       -- distinct people with accepted reports
  ('verify_max_cv', '0.25'),           -- max coefficient of variation for numbers
  ('verify_min_agreement', '0.66')     -- min majority share for yes/no answers (2 of 3 passes)
on conflict (key) do nothing;

-- Pure consensus over a JSON array of parameter objects for one feature.
-- Returns {"params": {...}, "consistent": bool, "issues": [...]}.
create or replace function am_consensus(p_feature text, p_param_sets jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  p am_parameter;
  n int;
  med numeric;
  cv numeric;
  t int;
  f int;
  params jsonb := '{}'::jsonb;
  issues jsonb := '[]'::jsonb;
  max_cv numeric := am_setting_num('verify_max_cv');
  min_agree numeric := am_setting_num('verify_min_agreement');
begin
  for p in select * from am_parameter where feature_type = p_feature loop
    if p.datatype = 'number' then
      select count(*),
             percentile_cont(0.5) within group (order by v),
             case when count(*) >= 2 and avg(v) <> 0 then stddev_pop(v) / abs(avg(v)) end
        into n, med, cv
      from (
        select (s -> p.key #>> '{}')::numeric as v
        from jsonb_array_elements(p_param_sets) s
        where jsonb_typeof(s -> p.key) = 'number'
      ) x;
      continue when n = 0;
      params := params || jsonb_build_object(p.key, round(med, 2));
      if cv is not null and cv > max_cv then
        issues := issues || jsonb_build_object('param', p.key, 'reason', 'values disagree',
          'cv', round(cv, 3));
      end if;
    else
      select count(*) filter (where s -> p.key = 'true'::jsonb),
             count(*) filter (where s -> p.key = 'false'::jsonb)
        into t, f
      from jsonb_array_elements(p_param_sets) s;
      continue when t + f = 0;
      if greatest(t, f)::numeric / (t + f) < min_agree then
        issues := issues || jsonb_build_object('param', p.key, 'reason', 'answers disagree',
          'yes', t, 'no', f);
      else
        params := params || jsonb_build_object(p.key, t > f);
      end if;
    end if;
  end loop;
  return jsonb_build_object(
    'params', params,
    'consistent', jsonb_array_length(issues) = 0,
    'issues', issues
  );
end;
$$;

-- Recompute one place from its accepted reports. Returns true when it was
-- published by this call.
create or replace function am_verify_node(p_node_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  node am_node;
  feat record;
  c jsonb;
  s int;
  consensus jsonb := '{}'::jsonb;
  scores jsonb := '{}'::jsonb;
  issues jsonb := '{}'::jsonb;
  reporters int;
  consistent boolean := true;
  rating int;
  passes boolean;
  published_now boolean := false;
begin
  select * into node from am_node where id = p_node_id for update;
  if not found then
    return false;
  end if;

  select count(distinct user_id) into reporters
  from am_report where node_id = p_node_id and status = 'accepted';

  for feat in
    select feature_type, jsonb_agg(params) as sets
    from am_report
    where node_id = p_node_id and status = 'accepted'
    group by feature_type
  loop
    c := am_consensus(feat.feature_type, feat.sets);
    consensus := consensus || jsonb_build_object(feat.feature_type, c -> 'params');
    if not (c ->> 'consistent')::boolean then
      consistent := false;
      issues := issues || jsonb_build_object(feat.feature_type, c -> 'issues');
    end if;
    s := am_score_feature(feat.feature_type, c -> 'params');
    if s is not null then
      scores := scores || jsonb_build_object(feat.feature_type, s);
    end if;
  end loop;

  select round(avg(value::int)) into rating from jsonb_each_text(scores);
  passes := consistent and reporters >= am_setting_num('verify_min_reporters') and rating is not null;

  update am_node set
    reporter_count = reporters,
    verification = jsonb_build_object(
      'checked_at', now(),
      'passed', passes,
      'reporters', reporters,
      'required_reporters', am_setting_num('verify_min_reporters'),
      'issues', issues
    ),
    -- only verified data reaches the public rating
    consensus = case when passes then consensus else am_node.consensus end,
    feature_scores = case when passes then scores else am_node.feature_scores end,
    rating = case when passes then rating else am_node.rating end,
    rating_band = case when passes then am_band_for(rating) else am_node.rating_band end,
    status = case when passes then 'published' else am_node.status end,
    verified_at = case when passes then now() else am_node.verified_at end
  where id = p_node_id;

  published_now := passes and node.status = 'pending';

  -- privacy: drop the submit-time location once a report has been used
  update am_report set processed_at = now(), submitted_from = null
  where node_id = p_node_id and processed_at is null;

  return published_now;
end;
$$;

-- The worker entry point. Returns how many places were published.
create or replace function am_run_verification()
returns int
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  nid uuid;
  published int := 0;
begin
  for nid in select distinct node_id from am_report where processed_at is null loop
    if am_verify_node(nid) then
      published := published + 1;
    end if;
  end loop;
  return published;
end;
$$;

revoke all on function am_verify_node from public, anon, authenticated;
revoke all on function am_run_verification from public, anon, authenticated;
