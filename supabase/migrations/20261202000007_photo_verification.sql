-- The worker also approves photos: when a place passes verification, the
-- photos of its accepted reports become visible (am_report.photos_public).
-- Photos of flagged reports, or of a place whose reports disagree, stay hidden.
-- Same function as in 000004 plus the photo step.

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

  -- photos of verified reports become visible; nothing else ever is
  if v_passes then
    update am_report r set photos_public = true
    where r.node_id = p_node_id and r.status = 'accepted'
      and cardinality(r.photos) > 0 and not r.photos_public;
  end if;

  -- privacy: drop the submit-time location once a report has been used
  update am_report r set processed_at = now(), submitted_from = null
  where r.node_id = p_node_id and r.processed_at is null;

  return v_passes and v_node.status = 'pending';
end;
$$;

revoke all on function am_verify_node from public, anon, authenticated;
