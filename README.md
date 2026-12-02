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
Design: `docs/design/redesign-plan.md` (research, tokens, contrast ratios) and
`docs/design/mockup.html`.

- Tabs: Map, Nearby, Report (action), Me. A 2-step intro explains the symbols
  and asks for the person's needs (wheelchair, walking aid, stroller, low
  vision); places are scored on the features that matter for those needs.
- Each status has its own shape, status badge, colour and words (circle,
  rounded square, octagon, dashed ring), so colour is never the only cue.
- Place card: score ring, a sentence for the needs, who verified it and when,
  Directions (phone's maps app), Report, Share, measured facts, photos.
- Reporting is one plain question per screen, with "Not sure", optional
  measuring (stepper or typing), a plausibility check, a warning when the
  person is too far away, photos and a review. Report at your location picks
  the place already within 30 m.
- Works with large text (tested at 200%) and dark mode.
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

Or put both values in `supabase.env.json` (gitignored, never commit it):

```json
{ "SUPABASE_URL": "https://<project>.supabase.co", "SUPABASE_KEY": "<publishable key>" }
```

```bash
flutter run --dart-define-from-file=supabase.env.json
```

To run the worker by hand during a demo: `select am_run_verification();`

End-to-end check against the live project, through the same public API the app
uses (anonymous users, publishable key). It adds reports to "Demo Central Hospital":

```bash
node tool/live_smoke.mjs submit   # 3 agreeing reports, 1 far away, 1 implausible
# wait for the cron job (5 min) or run: select am_run_verification();
node tool/live_smoke.mjs check    # the place is rated from the consensus
node tool/live_smoke.mjs photos   # upload rules, privacy of unverified photos
# run the worker again
node tool/live_smoke.mjs photos-pending    # verified, but private until a moderator approves
# approve the photo in the app's moderator screen
node tool/live_smoke.mjs photos-approved   # now public
node tool/live_smoke.mjs moderation        # ordinary users are refused
```

### Moderation

People check what the automation cannot. The map's shield button (Live mode
only) opens the moderator sign-in. The review queue has three tabs:

- **Photos**: approve or hide the photos of each report.
- **Flagged**: reports sent from too far away, with poor GPS or without
  location. Accept one when the data is right, or reject it with a reason.
  The place is re-checked by the worker on its next run.
- **Disagreements**: places whose reports disagree, with the parameters in
  question.

Every decision is stored in `am_moderation_log`. Moderators are added only
with database access; the app cannot grant the role. To add one:

1. Supabase → Authentication → Users → Add user (email, password, auto-confirm).
2. In the SQL editor:
   `insert into am_moderator (user_id, note) select id, 'course demo' from auth.users where email = '<their email>';`

### Photo evidence

A report can carry up to 3 photos (optional). The app removes EXIF (GPS
position), ICC and text metadata on the phone, downscales to 1600 px and
uploads to the private `report-photos` bucket under a random name with no user
id in it. Clients can upload but never delete or overwrite, so a published
photo cannot be swapped later. Others see a photo only after the worker has
verified its report on a published place AND a moderator has approved it; a
resubmitted report with new photos goes back to review. Uploads are capped at 20 per person
per hour, JPEG only, 5 MB each.

Known limits: a client can choose
how long its signed URLs last, and photos of rejected or replaced reports
stay in storage (private) until a cleanup job is added.

## Tests

```bash
flutter analyze
flutter test                      # engine, sanitize, demo repo, SQL seed sync, widgets, 200% text
dart run tool/gen_rules_sql.dart  # after editing the ontology
```

The SQL logic can be checked on plain local Postgres (no PostGIS needed):

```bash
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f test/sql/local_stubs.sql -f supabase/migrations/20261201000001_ontology_schema.sql -f supabase/migrations/20261201000002_ontology_seed.sql -f supabase/migrations/20261201000004_verification_worker.sql -f test/sql/consensus_test.sql -f test/sql/worker_test.sql
```

`local_stubs.sql` copies every non-spatial column of `am_node` and `am_report`,
so a plpgsql variable that clashes with a column name fails here as it would on
Supabase.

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
