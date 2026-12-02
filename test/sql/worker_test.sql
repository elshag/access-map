-- Worker tests: am_verify_node / am_run_verification on the stub tables.
-- Run after local_stubs.sql and migrations 000001, 000002, 000004, 000007.
do $$
declare
  pending_id uuid;
  split_id uuid;
  n am_node;
  published int;
begin
  delete from am_node;

  -- a crowd place with 3 agreeing reporters and 1 flagged report
  insert into am_node (status) values ('pending') returning id into pending_id;
  insert into am_report (node_id, user_id, feature_type, params, status, submitted_from, photos) values
    (pending_id, gen_random_uuid(), 'entrance', '{"door_clear_width_mm": 1000, "threshold_height_mm": 10, "step_free": true}', 'accepted', 'POINT(0 0)', '{a/1.jpg}'),
    (pending_id, gen_random_uuid(), 'entrance', '{"door_clear_width_mm": 1020, "threshold_height_mm": 12, "step_free": true}', 'accepted', 'POINT(0 0)', '{}'),
    (pending_id, gen_random_uuid(), 'entrance', '{"door_clear_width_mm": 990, "threshold_height_mm": 11, "step_free": true}', 'accepted', 'POINT(0 0)', '{}'),
    (pending_id, gen_random_uuid(), 'entrance', '{"step_free": false}', 'flagged', 'POINT(0 0)', '{b/1.jpg}');

  -- a place where two people disagree on a yes/no answer
  insert into am_node (status) values ('pending') returning id into split_id;
  insert into am_report (node_id, user_id, feature_type, params, status) values
    (split_id, gen_random_uuid(), 'tactile_paving', '{"present": true}', 'accepted'),
    (split_id, gen_random_uuid(), 'tactile_paving', '{"present": false}', 'accepted'),
    (split_id, gen_random_uuid(), 'tactile_paving', '{"present": true}', 'accepted'),
    (split_id, gen_random_uuid(), 'tactile_paving', '{"present": false}', 'accepted');
  update am_report set photos = '{c/1.jpg}'
  where id = (select id from am_report where node_id = split_id and params ->> 'present' = 'true' limit 1);

  published := am_run_verification();
  assert published = 1, 'exactly one place should be published, got ' || published;

  select * into n from am_node where id = pending_id;
  assert n.status = 'published', 'agreeing place should be published';
  assert n.reporter_count = 3, 'flagged report must not count: ' || n.reporter_count;
  assert (n.consensus -> 'entrance' ->> 'door_clear_width_mm')::numeric = 1000, 'median width: ' || n.consensus;
  assert n.feature_scores -> 'entrance' = '100'::jsonb, 'entrance score: ' || n.feature_scores;
  assert n.rating = 100 and n.rating_band = 'accessible', 'rating: ' || n.rating;
  assert not exists (select 1 from am_report where node_id = pending_id and submitted_from is not null),
    'submit-time location must be cleared after processing';
  assert (select photos_public from am_report where 'a/1.jpg' = any (photos)),
    'photo of a verified report becomes public';
  assert not (select photos_public from am_report where 'b/1.jpg' = any (photos)),
    'photo of a flagged report stays hidden';
  assert not exists (select 1 from am_report where node_id = pending_id and photos_public and cardinality(photos) = 0),
    'reports without photos are left alone';

  -- measurements that spread too much (cv > 0.25) block publishing
  update am_report set params = params || '{"threshold_height_mm": 20}', processed_at = null
  where node_id = pending_id and params ->> 'door_clear_width_mm' = '990';
  update am_node set status = 'pending' where id = pending_id;
  assert am_run_verification() = 0, 'disagreeing thresholds must not publish';
  select * into n from am_node where id = pending_id;
  assert n.verification -> 'issues' -> 'entrance' -> 0 ->> 'param' = 'threshold_height_mm',
    'verdict should name the disagreeing parameter: ' || n.verification;
  update am_report set params = params || '{"threshold_height_mm": 11}', processed_at = null
  where node_id = pending_id and params ->> 'door_clear_width_mm' = '990';
  assert am_run_verification() = 1, 'fixed reports publish again';

  select * into n from am_node where id = split_id;
  assert n.status = 'pending', 'split answers must stay pending';
  assert n.rating is null, 'split place must not be rated';
  assert (n.verification ->> 'passed')::boolean = false, 'verdict should say not passed';
  assert not exists (select 1 from am_report where node_id = split_id and photos_public),
    'photos of a place whose reports disagree stay hidden';

  assert am_run_verification() = 0, 'second run has nothing new to process';

  raise notice 'worker_test: all checks passed';
end $$;
