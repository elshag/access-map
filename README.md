# Access Map

Crowdsourced map of pedestrian accessibility around medical facilities.
People drop a pin, log structural parameters (ramp slope, door width,
tactile paving…), and see an accessibility rating computed from a
compliance ontology. A verification worker publishes a place only after
several people report it and their reports agree.

University project. Flutter app + Supabase (PostgreSQL/PostGIS).

## Architecture

```mermaid
flowchart LR
  subgraph App[Flutter app]
    M[Map screen<br/>flutter_map + OSM] --> F[Report form<br/>generated from ontology]
    F --> E[RatingEngine<br/>live preview]
  end
  O[(ontology/accessibility.jsonld)] --> E
  O -->|tool/gen_rules_sql.dart| S[(am_parameter<br/>am_rating_band)]
  F -->|rpc am_submit_report| R[(am_report)]
  M -->|rpc am_nodes_geojson| N[(am_node<br/>PostGIS geography)]
  subgraph DB[Supabase Postgres]
    S --> SAN[am_sanitize / am_score_feature]
    R --> W[am_run_verification<br/>pg_cron every 5 min]
    W -->|consensus + thresholds| N
  end
```

### 1. Knowledge engineering layer
- `ontology/accessibility.jsonld` is the single source of truth: JSON-LD with
  OWL classes for each feature type (`am:Ramp`, `am:Entrance`,
  `am:TactilePaving`, `am:Sidewalk`, `am:AccessibleToilet`,
  `am:AccessibleParking`), their measurable parameters, plausible ranges and
  compliance rules. Every rule cites the 2010 ADA Standards section it comes from.
- **Scoring.** Feature score = 100 × (weights of passed rules) / (weights of
  evaluated rules). Values nobody filled in are not evaluated. A failed
  *critical* rule caps the feature at 49. The facility rating is the mean of its
  feature scores. Bands: 85+ accessible, 50–84 partial, below 50 not accessible.
- The same rules run in two places: `lib/ontology/rating_engine.dart` for an
  instant preview in the app, and SQL (`am_sanitize`, `am_score_feature`) for
  the authoritative score. The SQL rows are generated from the JSON-LD, and both
  implementations are checked against one shared fixture file
  (`test/fixtures/scoring_cases.json`).

### 2. Data sanitization
`am_submit_report` (security definer, the only write path) rejects unknown
feature types and parameters, wrong types and implausible values (a ramp
slope of 80% is a typo, not a measurement). It also rate-limits reporters.
A report always replaces the same person's earlier report for the same place
and feature, so nobody can stack votes.

### 3. Automation and orchestration
`am_run_verification()` runs every 5 minutes through pg_cron:
1. **Cross-references** each report with existing places: a pin within 30 m of
   a known place (including the reference dataset in `supabase/seed.sql`) joins
   it instead of creating a duplicate.
2. **Checks location**: a report counts only if the device was within 150 m of
   the place with GPS accuracy of 100 m or better. Otherwise it is stored but flagged.
3. **Builds a consensus** per feature: median for numbers, majority for yes/no.
4. **Validates thresholds**: at least 3 distinct reporters, numeric spread
   (coefficient of variation) of 0.25 or less, and yes/no agreement of at least 2/3.
5. **Publishes** the place with its rating when everything passes. The verdict,
   including any disagreeing parameter, is stored in `am_node.verification`.

**Privacy.** The app reads the location once, when a report is sent, and never
tracks it in the background. The worker clears the stored position as soon as
the report has been processed. Accounts are anonymous Supabase users: no names,
no emails.

### 4. Mobile app
- Map with color + icon + text pins (color is never the only cue) and band filters.
- Tap a place to see each feature's rule checks with measured values.
- Long-press the map to add a new place, or use "Report where I am".
- Without backend keys the app runs on built-in demo data (`assets/demo/`),
  using the same ontology rules.

## Run

```bash
flutter pub get
flutter run                       # demo data, no backend needed
```

With Supabase:
1. Create a project at supabase.com. Then go to Authentication → Sign In / Providers
   and enable **Anonymous sign-ins**.
2. In the SQL editor, run the files in `supabase/migrations/` in order, then
   `supabase/seed.sql` (optional demo places).
3. Run the app with your project URL and publishable key:

```bash
flutter run --dart-define=SUPABASE_URL=https://<project>.supabase.co --dart-define=SUPABASE_KEY=<publishable key>
```

To run the worker by hand during a demo: `select am_run_verification();`

## Tests

```bash
flutter analyze
flutter test                      # engine, sanitize, demo repo, SQL seed sync, widgets
dart run tool/gen_rules_sql.dart  # after editing the ontology
```

The SQL logic can be checked on plain local Postgres (no PostGIS needed):

```bash
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f test/sql/local_stubs.sql -f supabase/migrations/20261201000001_ontology_schema.sql -f supabase/migrations/20261201000002_ontology_seed.sql -f supabase/migrations/20261201000004_verification_worker.sql -f test/sql/consensus_test.sql
```

```bash
DATABASE_URL=postgres://... dart run tool/sql_scoring_check.dart
```

## Project layout

| Path | What |
|---|---|
| `ontology/accessibility.jsonld` | Ontology: feature types, parameters, rules |
| `lib/ontology/` | Ontology parser and rating engine |
| `lib/data/` | Models (GeoJSON), Supabase and demo repositories, location |
| `lib/ui/` | Map, place details, report form |
| `supabase/migrations/` | Schema, generated rules, PostGIS, RPCs, worker, schedule |
| `tool/` | SQL generator and SQL/Dart parity check |
| `test/` | Dart tests, SQL tests, shared fixtures |

## Limitations
- Thresholds follow the US ADA standard. Armenian or EU norms can be added as
  another rule set in the ontology.
- Photos are not supported yet.
- The PostGIS migrations (000003, 000005) were written for Supabase and were
  not run locally. Only the non-spatial SQL was tested on local Postgres.
