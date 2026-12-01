-- Knowledge engineering layer: ontology tables, sanitization and scoring.
-- Rows are generated from ontology/accessibility.jsonld (see 000002 seed).
-- This file has no PostGIS dependency so it can be tested on plain Postgres.

create table if not exists am_setting (
  key text primary key,
  value text not null
);

create table if not exists am_rating_band (
  id text primary key,
  label text not null,
  min_score int not null
);

create table if not exists am_feature_type (
  key text primary key,
  iri text not null unique,
  label text not null
);

create table if not exists am_parameter (
  feature_type text not null references am_feature_type (key) on delete cascade,
  key text not null,
  iri text not null,
  label text not null,
  datatype text not null check (datatype in ('number', 'boolean')),
  unit text,
  plausible_min numeric,
  plausible_max numeric,
  rule_op text check (rule_op in ('max', 'min', 'is_true')),
  rule_value numeric,
  severity text check (severity in ('critical', 'major', 'minor')),
  weight int check (weight > 0),
  source text,
  primary key (feature_type, key)
);

create or replace function am_setting_num(p_key text)
returns numeric language sql stable
as $$ select value::numeric from am_setting where key = p_key $$;

-- Sanitization: rejects unknown feature types or keys, wrong types and
-- implausible values. Returns the params with nulls removed.
create or replace function am_sanitize(p_feature text, p_params jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  e record;
  p am_parameter;
  v numeric;
  clean jsonb := '{}'::jsonb;
begin
  if not exists (select 1 from am_feature_type where key = p_feature) then
    raise exception 'Unknown feature type: %', p_feature using errcode = '22023';
  end if;
  if p_params is null or jsonb_typeof(p_params) <> 'object' then
    raise exception 'Parameters must be a JSON object' using errcode = '22023';
  end if;

  for e in select * from jsonb_each(p_params) loop
    select * into p from am_parameter where feature_type = p_feature and key = e.key;
    if not found then
      raise exception 'Unknown parameter "%" for %', e.key, p_feature using errcode = '22023';
    end if;
    continue when jsonb_typeof(e.value) = 'null';

    if p.datatype = 'boolean' then
      if jsonb_typeof(e.value) <> 'boolean' then
        raise exception '% must be yes/no', e.key using errcode = '22023';
      end if;
    else
      if jsonb_typeof(e.value) <> 'number' then
        raise exception '% must be a number', e.key using errcode = '22023';
      end if;
      v := (e.value #>> '{}')::numeric;
      if (p.plausible_min is not null and v < p.plausible_min)
         or (p.plausible_max is not null and v > p.plausible_max) then
        raise exception '% % is outside the plausible range %–%',
          p.label, v, p.plausible_min, p.plausible_max using errcode = '22023';
      end if;
    end if;
    clean := clean || jsonb_build_object(e.key, e.value);
  end loop;
  return clean;
end;
$$;

-- Scoring: mirror of lib/ontology/rating_engine.dart (RatingEngine.evaluate).
-- Returns 0–100, or null when no rule could be evaluated.
create or replace function am_score_feature(p_feature text, p_params jsonb)
returns int
language plpgsql
stable
as $$
declare
  p am_parameter;
  raw jsonb;
  passed boolean;
  earned int := 0;
  total int := 0;
  critical_failed boolean := false;
  cap int := (select value::int from am_setting where key = 'critical_cap');
  score int;
begin
  for p in
    select * from am_parameter
    where feature_type = p_feature and rule_op is not null
  loop
    raw := p_params -> p.key;
    continue when raw is null or jsonb_typeof(raw) = 'null';
    passed := case p.rule_op
      when 'max' then (raw #>> '{}')::numeric <= p.rule_value
      when 'min' then (raw #>> '{}')::numeric >= p.rule_value
      when 'is_true' then raw = 'true'::jsonb
    end;
    total := total + p.weight;
    if passed then
      earned := earned + p.weight;
    elsif p.severity = 'critical' then
      critical_failed := true;
    end if;
  end loop;

  if total = 0 then
    return null;
  end if;
  score := round(100.0 * earned / total);
  if critical_failed and score > cap then
    score := cap;
  end if;
  return score;
end;
$$;

create or replace function am_band_for(p_score int)
returns text
language sql
stable
as $$
  select id from am_rating_band
  where p_score is not null and p_score >= min_score
  order by min_score desc
  limit 1;
$$;
