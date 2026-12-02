-- Moderation tests. Run after local_stubs.sql and migrations 000001, 000002,
-- 000004, 000007, 000008.
do $$
declare
  mod_id uuid := gen_random_uuid();
  someone uuid := gen_random_uuid();
  photo_owner uuid := gen_random_uuid();
  node_id uuid;
  photo_rep uuid;
  flagged_rep uuid;
  own_rep uuid;
  seen timestamptz;
  q jsonb;
  failed text;
begin
  delete from am_node;
  delete from am_moderator;
  delete from am_moderation_log;
  insert into am_moderator (user_id) values (mod_id);

  insert into am_node (status) values ('pending') returning id into node_id;
  insert into am_report (node_id, user_id, feature_type, params, status, photos) values
    (node_id, photo_owner, 'entrance', '{"door_clear_width_mm": 1000, "step_free": true}', 'accepted', '{p1.jpg}')
    returning id into photo_rep;
  insert into am_report (node_id, user_id, feature_type, params, status) values
    (node_id, gen_random_uuid(), 'entrance', '{"door_clear_width_mm": 1010, "step_free": true}', 'accepted');
  insert into am_report (node_id, user_id, feature_type, params, status, flag_reason, photos) values
    (node_id, gen_random_uuid(), 'entrance', '{"door_clear_width_mm": 990, "step_free": true}', 'flagged', 'low_accuracy', '{f1.jpg}')
    returning id into flagged_rep;
  -- the moderator's own report
  insert into am_report (node_id, user_id, feature_type, params, status, photos) values
    (node_id, mod_id, 'ramp', '{"running_slope_pct": 6}', 'flagged', '{m1.jpg}')
    returning id into own_rep;

  -- a photo name belongs to one report only
  begin
    insert into am_report (node_id, user_id, feature_type, params, status, photos) values
      (node_id, photo_owner, 'ramp', '{"running_slope_pct": 5}', 'accepted', '{p1.jpg}');
    failed := null;
  exception when invalid_parameter_value then failed := sqlerrm;
  end;
  assert failed like 'A photo can only be used in one report%', 'photo reuse must be refused';

  -- not a moderator: every moderation call is refused
  perform set_config('test.uid', someone::text, true);
  assert not am_is_moderator(), 'ordinary user is not a moderator';
  begin
    perform am_mod_queue();
    failed := null;
  exception when insufficient_privilege then failed := sqlerrm;
  end;
  assert failed = 'Moderators only', 'queue must be refused to non-moderators';
  select created_at into seen from am_report where id = photo_rep;
  begin
    perform am_mod_review_photos(photo_rep, seen, 'approved');
    failed := null;
  exception when insufficient_privilege then failed := sqlerrm;
  end;
  assert failed = 'Moderators only', 'photo review must be refused to non-moderators';

  -- an anonymous session never counts as a moderator, even if listed
  perform set_config('test.uid', mod_id::text, true);
  perform set_config('test.jwt', '{"is_anonymous": true}', true);
  assert not am_is_moderator(), 'anonymous session is never a moderator';
  perform set_config('test.jwt', '{"is_anonymous": false}', true);
  assert am_is_moderator(), 'listed signed-in account is a moderator';

  -- 2 accepted entrance reporters only: the worker does not publish yet
  assert am_run_verification() = 0, 'two reporters are not enough';

  q := am_mod_queue();
  assert jsonb_array_length(q -> 'photos') = 3, 'three reports with photos wait: ' || (q -> 'photos');
  assert jsonb_array_length(q -> 'flagged') = 2, 'two flagged reports wait: ' || (q -> 'flagged');

  -- nobody reviews their own report
  select created_at into seen from am_report where id = own_rep;
  begin
    perform am_mod_review_photos(own_rep, seen, 'approved');
    failed := null;
  exception when insufficient_privilege then failed := sqlerrm;
  end;
  assert failed = 'You cannot review your own report', 'self-review must be refused';

  -- approving the photos of a flagged report does not settle the report
  select created_at into seen from am_report where id = flagged_rep;
  perform am_mod_review_photos(flagged_rep, seen, 'approved');
  assert jsonb_array_length(am_mod_queue() -> 'flagged') = 2, 'flagged report still waits for accept/reject';

  -- accepting the flagged report gives the 3rd reporter; the worker re-checks
  perform am_mod_review_report(flagged_rep, seen, 'accepted', 'GPS was poor but values match');
  assert (select processed_at is null and status = 'accepted' from am_report where id = flagged_rep),
    'accepted report goes back to the worker';
  assert am_run_verification() = 1, 'place is published after the moderator accepted the 3rd report';
  assert (select photos_public from am_report where id = photo_rep), 'worker verified the photo report';

  -- verified but not yet approved by a person: still private
  assert not am_photo_is_public('p1.jpg'), 'photo needs moderator approval';

  -- the reporter changes the photo while the moderator looks at the old one
  select created_at into seen from am_report where id = photo_rep;
  update am_report set photos = '{p2.jpg}', created_at = now() + interval '1 second', processed_at = null
  where id = photo_rep;   -- what am_submit_report does on resubmission
  begin
    perform am_mod_review_photos(photo_rep, seen, 'approved');
    failed := null;
  exception when serialization_failure then failed := sqlerrm;
  end;
  assert failed like 'This report changed since you opened it%', 'stale approval must be refused';
  assert (select photo_review from am_report where id = photo_rep) = 'pending', 'new photo is not approved';

  select created_at into seen from am_report where id = photo_rep;
  perform am_mod_review_photos(photo_rep, seen, 'approved');
  perform am_run_verification();
  assert am_photo_is_public('p2.jpg'), 'approved and verified photo is public';
  assert not am_photo_is_public('p1.jpg'), 'the replaced photo is not public';
  perform am_mod_review_photos(photo_rep, seen, 'hidden', 'face visible');
  assert not am_photo_is_public('p2.jpg'), 'hidden photo is private again';

  -- rejecting needs a reason; resubmitting brings the report back flagged
  begin
    perform am_mod_review_report(photo_rep, seen, 'rejected');
    failed := null;
  exception when invalid_parameter_value then failed := sqlerrm;
  end;
  assert failed = 'Say why the report is rejected', 'rejecting without a reason is refused';
  perform am_mod_review_report(photo_rep, seen, 'rejected', 'photo is of another building');
  assert (select status = 'rejected' and not photos_public from am_report where id = photo_rep),
    'rejected report is out and its photos are private';
  update am_report set status = 'accepted', params = '{"door_clear_width_mm": 1200}',
    created_at = now() + interval '2 seconds'
  where id = photo_rep;   -- resubmission that would claim 'accepted'
  assert (select status = 'flagged' and flag_reason = 'resubmitted_after_rejection' and reviewed_at is null
          from am_report where id = photo_rep),
    'a rejected report cannot be undone by resubmitting';
  assert exists (select 1 from jsonb_array_elements(am_mod_queue() -> 'flagged') x
                 where x ->> 'report_id' = photo_rep::text),
    'the resubmitted report is back in the flagged queue';

  assert (select count(*) from am_moderation_log where moderator = mod_id) = 5,
    'every decision is logged: ' || (select count(*) from am_moderation_log);
  assert (select photos from am_moderation_log where action = 'photos_hidden') = '{p2.jpg}',
    'the log keeps what was decided on';

  raise notice 'moderation_test: all checks passed';
end $$;
