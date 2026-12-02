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
  -- v_ prefix: these must not collide with am_node column names in the UPDATE
  v_node am_node;
  v_feat record;
  v_c jsonb;
  v_s int;
  v_consensus jsonb := '{}'::jsonb;
  v_scores jsonb := '{}'::jsonb;
  v_issues jsonb := '{}'::jsonb;
  v_reporters int;
  v_consistent boolean := true;
  v_rating int;
  v_passes boolean;
begin
  select * into v_node from am_node where id = p_node_id for update;
  if not found then
    return false;
  end if;

  select count(distinct r.user_id) into v_reporters
  from am_report r where r.node_id = p_node_id and r.status = 'accepted';

  for v_feat in
    select r.feature_type, jsonb_agg(r.params) as sets
    from am_report r
    where r.node_id = p_node_id and r.status = 'accepted'
    group by r.feature_type
  loop
    v_c := am_consensus(v_feat.feature_type, v_feat.sets);
    v_consensus := v_consensus || jsonb_build_object(v_feat.feature_type, v_c -> 'params');
    if not (v_c ->> 'consistent')::boolean then
      v_consistent := false;
      v_issues := v_issues || jsonb_build_object(v_feat.feature_type, v_c -> 'issues');
    end if;
    v_s := am_score_feature(v_feat.feature_type, v_c -> 'params');
    if v_s is not null then
      v_scores := v_scores || jsonb_build_object(v_feat.feature_type, v_s);
    end if;
  end loop;

  select round(avg(e.value::int)) into v_rating from jsonb_each_text(v_scores) e;
  v_passes := v_consistent
    and v_reporters >= am_setting_num('verify_min_reporters')
    and v_rating is not null;

  update am_node n set
    reporter_count = v_reporters,
    verification = jsonb_build_object(
      'checked_at', now(),
      'passed', v_passes,
      'reporters', v_reporters,
      'required_reporters', am_setting_num('verify_min_reporters'),
      'issues', v_issues
    ),
    -- only verified data reaches the public rating
    consensus = case when v_passes then v_consensus else n.consensus end,
    feature_scores = case when v_passes then v_scores else n.feature_scores end,
    rating = case when v_passes then v_rating else n.rating end,
    rating_band = case when v_passes then am_band_for(v_rating) else n.rating_band end,
    status = case when v_passes then 'published' else n.status end,
    verified_at = case when v_passes then now() else n.verified_at end
  where n.id = p_node_id;

  -- privacy: drop the submit-time location once a report has been used
  update am_report r set processed_at = now(), submitted_from = null
  where r.node_id = p_node_id and r.processed_at is null;

  return v_passes and v_node.status = 'pending';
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
