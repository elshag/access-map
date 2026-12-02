-- Stubs so the worker migration can be loaded and run on plain local
-- Postgres (no Supabase roles, no PostGIS, no auth schema).
-- The tables copy every non-spatial column of the real ones, so name clashes
-- between plpgsql variables and columns show up here too.
-- Never apply this to Supabase.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$;

create table if not exists am_node (
  id uuid primary key default gen_random_uuid(),
  name text not null default 'stub',
  category text not null default 'other',
  geom text,
  source text not null default 'crowd',
  status text not null default 'pending',
  rating int,
  rating_band text,
  feature_scores jsonb not null default '{}'::jsonb,
  consensus jsonb not null default '{}'::jsonb,
  verification jsonb not null default '{}'::jsonb,
  reporter_count int not null default 0,
  created_at timestamptz not null default now(),
  verified_at timestamptz
);

create table if not exists am_report (
  id uuid primary key default gen_random_uuid(),
  node_id uuid not null references am_node (id) on delete cascade,
  user_id uuid not null,
  feature_type text not null,
  params jsonb not null,
  score int,
  submitted_from text,
  location_accuracy_m numeric,
  distance_m numeric,
  status text not null,
  flag_reason text,
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  photos text[] not null default '{}',
  photos_public boolean not null default false,
  unique (node_id, user_id, feature_type)
);

-- auth.uid() as on Supabase, driven by the test: set test.uid = '<uuid>'.
create schema if not exists auth;
create or replace function auth.uid() returns uuid
language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
-- auth.jwt() claims, driven by the test: set test.jwt = '{"is_anonymous": true}'.
create or replace function auth.jwt() returns jsonb
language sql stable as $$ select coalesce(nullif(current_setting('test.jwt', true), ''), '{}')::jsonb $$;
