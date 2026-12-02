-- Public read rules for moderation (needs Storage and PostGIS, so it is
-- separate from 000008).

-- Moderators can open every photo, including ones still waiting for review.
drop policy if exists "moderators see all photos" on storage.objects;
create policy "moderators see all photos" on storage.objects
  for select to authenticated
  using (bucket_id = 'report-photos' and am_is_moderator());

-- Place photos: verified by the worker AND approved by a moderator.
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
            where r.node_id = n.id and r.photos_public and r.photo_review = 'approved'
              and r.status = 'accepted'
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
