# Rebuild Plan — RP 26.0.2 Sprinklr-Custom Fork

This workspace is a clean rebuild on top of upstream RP 26.0.2 after the 6.0/`develop` path proved too unstable (see `../README.md` § "Why we rebuilt from stable").

## Phase 1 — Workspace bootstrap (DONE)

- [x] Sibling directory `/Users/aman.mohan/Documents/reportportal-stable`
- [x] Fresh clones of 7 core repos + kubernetes helm chart at 26.0.2 tags
- [x] `sprinklr-custom` branches seeded from upstream tags
- [x] `docker-compose.reportportal.yml` + `.env` + top-level `README.md`
- [x] `docs/` folder with widget PRD + this plan

## Phase 2 — Local-dev verification (IN PROGRESS: migrations / stack; prefer a **subset** dump for speed — see below)

Goal: prove the untouched upstream 26.0.2 stack runs and the three original blockers (EDITOR/VIEWER roles, missing SAML, DataStore requirement) are already gone on 5.15.x.

1. Bring up the stack with upstream images only (no local builds yet):
   ```bash
   cd /Users/aman.mohan/Documents/reportportal-stable
   docker compose -f docker-compose.reportportal.yml --profile core up -d
   ```
2. Wait ~10 min for `api` cold-start, then `curl http://localhost:8080/api/health`.
3. Log in with `superadmin` / `erebus`.
4. Verify manually:
   - Role dropdown on the Users/Project page shows **Project Manager**, **Member**, **Operator**, **Customer** (not EDITOR/VIEWER).
   - `GET /uat/info` returns `authExtensions` with `saml` key populated (even before configuring any provider).
   - `reportportal-uat` pod log shows no `No qualifying bean of type DataStore` errors.
5. Then destroy the empty DB and restore the production dump:
   ```bash
   docker compose -f docker-compose.reportportal.yml down -v
   docker volume rm reportportal-stable_postgres || true
   docker compose -f docker-compose.reportportal.yml up -d postgres
   docker cp <dump-file> reportportal-stable-postgres-1:/tmp/prod.dump
   docker exec -it reportportal-stable-postgres-1 \
     pg_restore --clean --if-exists --no-owner --no-privileges \
                -U rpuser -d reportportal /tmp/prod.dump
   docker compose -f docker-compose.reportportal.yml --profile core up -d
   ```
6. Confirm migrations run cleanly on the restored DB (5.14.x → 5.15.x delta).
7. Browse a couple of known projects to confirm data integrity.

### Use a subset of production data for local work (recommended)

Restoring **100%** of production makes `pg_restore`, index builds, and upgrades such as `1000_tms_initial` disproportionately slow. For day-to-day development and widget testing, aim for roughly **20–30% of row volume** (or fewer projects), while keeping **enough** launches, items, and attributes to exercise filters and the new widget.

Practical patterns:

1. **Subset after a one-time full restore (simplest operationally)**  
   Restore the full dump once into a **throwaway** Postgres instance, **delete or detach** data you do not need (e.g. keep an allowlist of `project_id` values and remove the rest in dependency-safe order, or keep N most recent launches per project via one-off SQL maintained by your team), then take a **new** `pg_dump -Fc` from that trimmed database and use **that** file for all future local restores. The second restore is much faster and every migration run stays smaller.

2. **Subset at the source (best if you can run SQL on a copy of prod)**  
   On a non-production clone, delete unneeded projects (or old launches) first, then `pg_dump -Fc` the result. Never run destructive deletes against real production for this.

3. **What to trim first (usually the bulk)**  
   Rows in `log`, large `test_item` trees, old `launch` runs, and attachment-related tables dominate size. Keeping a **small set of projects** plus **recent launches** often lands in the 20–30% target without losing realistic UI behavior.

4. **When you still need full prod**  
   Reserve a **full** restore for final migration validation or one-off debugging; keep **trimmed** dumps as the default for the `reportportal-stable` loop.

5. **Sprinklr policy for this workspace**  
   After restoring a copy of the database, reduce volume by keeping only the main project **`default_personal`** and, within it, only launches with **`start_time` in the last 60 days** (everything else deleted). A ready-to-run SQL script is in [`docs/sql/trim_to_default_personal_60d.sql`](sql/trim_to_default_personal_60d.sql). Run it **before** a long 5.15 migration on a full dump if you want a smaller, faster local cycle; or run it **after** migration on a full restore, then `pg_dump` a new file for next time. Always execute against a **non-production** copy.

### Note — very long final migration on large DBs

The official `reportportal/migrations:5.15.1` image includes `1000_tms_initial.up.sql` (TMS: large schema + data work). On a **restored production-sized** database this step can run for **over an hour** (you will see `version = 1000`, `dirty = true` in `schema_migrations` while it is in progress — that is normal **until the transaction completes**). Do not start a second `migrations` job or the full `api` stack until the first migration container exits and `dirty` is `false` (or the migration has clearly failed in logs and you need to recover manually). **Then** start the rest of the stack, e.g. `docker compose -f docker-compose.reportportal.yml --profile core up -d`, and verify `curl -s http://localhost:8080/api/health` and UI login.

A **smaller** database (subset dump) reduces time for this step as well as for `pg_restore` and routine index maintenance.

## Phase 3 — Widget redesign (NEXT)

See `WIDGET_PRD.md` for the source of truth and `WIDGET_DESIGN.md` for the implementation design.

### Backend (service-api)

- Add `ATTRIBUTE_TEST_STABILITY("attributeTestStability", true, false)` to `WidgetType.java`.
- New DTO `AttributeTestStabilitySummaryContent` with fields: `attributeValue`, `passedCount`, `failedCount`, `flakyCount`, `transitionalCount`, `switchCount`, `flakinessPercent`, `total`.
- Leaf DTO: reuse `CriteriaHistoryItem` or new `TestStabilityLeafItem` carrying `uniqueId`, `name`, `classification`, `transitions`, `flakinessPercent`, plus per-execution status booleans.
- `WidgetContentRepository` adds `attributeTestStabilitySummary(...)` and `testStabilityDetail(...)`.
- `WidgetContentRepositoryImpl`:
    - SQL: select last 10 executions per launch from the filter (windowed by `launch.number DESC`), then aggregate test cases by `unique_id` using `PARTITION BY unique_id ORDER BY start_time` for transition detection.
    - Classification computed in SQL via `CASE WHEN` over aggregated pass/fail/skip counts and transition count.
    - Do **not** exclude `SKIPPED` (per PRD §2.2).
- `AttributeTestStabilityContentLoader` implements `MultilevelLoadContentStrategy`; routes to summary/detail based on `currentLevel`.
- `AttributeTestStabilityContentValidator` implements `MultilevelValidatorStrategy`.
- Register in `WidgetConfig` (loadContentStrategy + buildFilterStrategy) and `WidgetValidatorConfig`.
- Add `"attributeTestStability"` to the `@In(allowedValues)` arrays in `WidgetRQ.java` and `WidgetPreviewRQ.java`.

### Frontend (service-ui)

- Add `ATTRIBUTE_TEST_STABILITY = 'attributeTestStability'` to `app/src/common/constants/widgetTypes.js`.
- Add i18n entry in `modals/common/messages.js`.
- New `attributeTestStabilityControls.jsx` (single launch filter + attribute-keys multi-level config).
- New widget folder `components/widgets/multiLevelWidgets/attributeTestStability/`:
    - Four columns per row: Passed · Failed · Flaky · Transitional.
    - Each cell renders as a `<a>` with `window.open(..., '_blank', 'noopener,noreferrer')` targeting the filtered test-case list.
    - Column headers clickable → sort state in component state.
    - Leaf level renders `TestsTableHeader + TestsTableBody` (not `TestsTableWidget`) to avoid the nested-scroll-wrapper zero-height bug we hit on 6.0.
- Register in `multiLevelWidgets/index.js`, `widgets/utils.js`, `widgets/index.js`, and `pages/.../modals/common/widgets.jsx`.

### Remove (or leave dormant)

- The upstream 5.15.x repos don't have `attributeTopTestCases` / `attributeFlakyTests` at all, so nothing to remove. They were 6.0-only additions.

## Phase 4 — Build + test

1. Build JAR: `cd service-api && ./gradlew bootJar -x test` (~20 s).
2. Build UI: `cd service-ui/app && npm ci && npm run build` (~2.5 min).
3. Build Docker images: `docker compose -f docker-compose.reportportal.yml build api ui`.
4. Cycle containers: `docker compose restart api ui`.
5. Validate widget end-to-end against the restored prod data:
    - Classification matches the PRD examples.
    - Hyperlinks open filtered test lists in new tabs.
    - Column sorting works at every level.
    - Large-data sanity: no widget timeout on a project with >10k test items.

## Phase 5 — Production migration (deferred)

Deferred per user decision — local-first. When ready:

1. Publish custom images to the registry (`reportportal-sprinklr/service-{api,ui,auth}:sprinklr-custom`).
2. Fork / vendor the 26.3.12 helm chart under `kubernetes-helm/` and wire in:
    - Image tag overrides.
    - DATASTORE_* env vars (S3 + IRSA role) — already first-class in the 26.3.12 chart.
    - SAML secret + ingress annotations for the customer's auth flow.
3. Decide between **fresh install + DB restore** (cleaner, user loses post-upgrade prod data) vs **in-place upgrade** of current 6.0-custom cluster (risky — may need schema triage).
4. Stage on `qa6` first, cut over prod only after a green week on qa6.

---

## Current status snapshot

- Workspace bootstrapped — 8 repos cloned, `sprinklr-custom` branches created, docker-compose + env + docs scaffolded.
- Zero code changes applied to any repo yet; every branch `HEAD` equals its upstream release commit.
- Next concrete step: **Phase 2 step 1** — `docker compose up` and confirm login / roles / SAML.
