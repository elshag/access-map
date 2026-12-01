-- Stubs so the worker migration can be loaded on plain local Postgres
-- (no Supabase roles, no PostGIS) to test am_consensus.
-- Never apply this to Supabase.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$;

-- minimal stand-in for the PostGIS table so plpgsql declarations resolve
create table if not exists am_node (id uuid primary key, status text);
