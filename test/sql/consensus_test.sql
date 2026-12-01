-- Consensus tests for the verification worker. Run on a database with
-- migrations 000001, 000002 and 000004 applied. Fails on the first wrong case.
do $$
declare
  c jsonb;
begin
  -- three people agree on a ramp: median values, consistent
  c := am_consensus('ramp', '[
    {"running_slope_pct": 7.0, "has_handrails": true},
    {"running_slope_pct": 7.5, "has_handrails": true},
    {"running_slope_pct": 8.0, "has_handrails": false}
  ]');
  assert (c ->> 'consistent')::boolean, 'agreeing ramp reports should be consistent: ' || c;
  assert (c -> 'params' ->> 'running_slope_pct')::numeric = 7.5, 'median slope should be 7.5: ' || c;
  assert (c -> 'params' -> 'has_handrails') = 'true'::jsonb, 'majority handrails should be true: ' || c;
  assert am_score_feature('ramp', c -> 'params') = 100, 'consensus ramp should score 100';

  -- one outlier measurement makes numbers disagree
  c := am_consensus('ramp', '[
    {"running_slope_pct": 4},
    {"running_slope_pct": 5},
    {"running_slope_pct": 15}
  ]');
  assert not (c ->> 'consistent')::boolean, 'spread slopes should be inconsistent: ' || c;
  assert c -> 'issues' -> 0 ->> 'param' = 'running_slope_pct', 'issue should name the slope: ' || c;

  -- a 1:1 split on yes/no is not enough agreement
  c := am_consensus('tactile_paving', '[{"present": true}, {"present": false}]');
  assert not (c ->> 'consistent')::boolean, 'split answers should be inconsistent: ' || c;
  assert not (c -> 'params' ? 'present'), 'split answer should not be in consensus: ' || c;

  -- parameters nobody filled in are left out
  c := am_consensus('entrance', '[{"step_free": true}, {"step_free": true}]');
  assert c -> 'params' = '{"step_free": true}'::jsonb, 'only filled params: ' || c;

  raise notice 'consensus_test: all 4 cases passed';
end $$;
