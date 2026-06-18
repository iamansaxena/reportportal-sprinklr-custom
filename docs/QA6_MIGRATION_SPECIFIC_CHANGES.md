# QA6 — specific migration changes (6.0-custom → 5.15.1-custom)

**Survey / assessment date:** 2026-06-16  
**Environment:** `spr-ops` on `qa6-selenium-gke-k8s-master-2-b`  
**Database:** PostgreSQL 16.6, ~**195 GB**, 92 public tables

This document highlights **QA6-only** schema and migration deltas discovered during the production read-only survey. It complements the runbook [`QA6_DB_MIGRATION_5_15_DOWNGRADE.md`](QA6_DB_MIGRATION_5_15_DOWNGRADE.md).

---

## 1. Root cause

QA6 runs **6.0-custom** application images while Jobs/Analyzer remain **5.15.x**. The database was advanced to a **custom golang-migrate version** that does not exist in the official `reportportal/migrations:5.15.1` image, blocking a clean downgrade.

| Finding | QA6 live value | Stable fork target |
|---------|----------------|-------------------|
| `schema_migrations.version` | **1001** | **113** (after schema validation) |
| `schema_migrations.dirty` | **false** | **false** |
| Application images | 6.0-custom (API/UI/UAT/Index) | 5.15.1-custom / 5.15.2-custom |
| Migrations job image | `reportportal/migrations:5.15.1` (max file **112** + repo **113**) | same |

Version **1001** is not a valid migration in either the 5.15.1 or 6.0 image paths used here — it matches the known TMS/manual bump pattern documented in [`PRODUCTION_SETUP_ISSUES_AND_FIXES.md`](PRODUCTION_SETUP_ISSUES_AND_FIXES.md) §1.

---

## 2. Confirmed schema gaps (must fix before 5.15 UAT/API)

These were verified via live metadata queries on `reportportal-postgresql-0` before backup:

### 2.1 Missing `onboarding` table

| Check | Result |
|-------|--------|
| `SELECT to_regclass('public.onboarding')` | **NULL** (table absent) |

**Impact:** API `/api/v1/onboarding` returns 500 (`relation "public.onboarding" does not exist`).

**Fix:** Run [`docs/sql/ensure_onboarding_table_5_15.sql`](sql/ensure_onboarding_table_5_15.sql) on staging restore first.

### 2.2 Missing UAT `project` columns

| Column | Present on QA6 |
|--------|----------------|
| `creation_date` | **No** |
| `project_type` | **No** |
| `organization_id` | **Yes** (6.x org model) |

**Impact:** UAT login fails with `column p1_0.creation_date does not exist`.

**Fix:** Run STEP 1 in [`docs/sql/qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) (same as [`fix_project_columns_for_5_15_uat.sql`](sql/fix_project_columns_for_5_15_uat.sql)).

**Note:** Leave `organization_id` in place — 5.15 services ignore extra columns. Do **not** drop 6.x tables unless staging proves startup failures.

### 2.3 6.x project roles (EDITOR / VIEWER)

6.0 authorization uses **EDITOR** / **VIEWER**; 5.15 UAT expects **MEMBER** / **CUSTOMER** (classic enum).

**Fix:** STEP 3 in [`qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) + [`fix_6x_editor_viewer_project_roles.sql`](sql/fix_6x_editor_viewer_project_roles.sql).

Also updates `groups_projects` where org groups exist.

### 2.4 6.x org tables present (informational)

| Object | Present |
|--------|---------|
| `groups` | **Yes** |
| `groups_projects` | **Yes** (role remap in STEP 3) |

5.15 authorization does not expose org/group APIs from 6.x. Extra tables are typically **inert** if services do not query them. Validate on staging; only drop after explicit schema diff if a service fails at startup.

### 2.5 Widget types

Sample widget types on QA6 did **not** include `testStabilityFlakiness`. Fork target **113** is a no-DDL marker for that widget — safe to set after other fixes if schema matches 5.15.1.

### 2.6 Missing `owned_entity.locked` (official migration 112)

| Check | QA6 before cutover fix |
|-------|------------------------|
| `owned_entity` columns | `id`, `owner`, `project_id` only — **no `locked`** |

**Impact:** Dashboard API 5000 — `column owned_entity.locked does not exist`.

**Cause:** Manual `UPDATE schema_migrations SET version = 113` without golang-migrate applying **112_lock_dashboard.up.sql**.

**Fix:** `ALTER TABLE owned_entity ADD COLUMN IF NOT EXISTS locked BOOLEAN DEFAULT FALSE;` — now **STEP 3b** in [`qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql).

### 2.7 Mixed-case project names (6.x → 5.15 login)

5.15 API uses `EntityUtils.normalizeId()` → **lowercase** project names in lookups. 6.x allowed mixed case (e.g. `PremergeValidation`).

**Impact:** 4040 after login when UI requests `premergevalidation`.

**Fix:** `UPDATE project SET name = lower(name) WHERE name <> lower(name);` — QA6 had **one** row (id=200).

### 2.8 `DATASTORE_TYPE` env (6.0 Helm vs 5.15 app)

| Env on 6.0 prod | 5.15 expects |
|-----------------|--------------|
| `DATASTORE_TYPE=aws-s3` | `DATASTORE_TYPE=s3` |

**Impact:** API/UAT fail at startup — no `DataStore` Spring bean.

**Fix:** `kubectl set env ... DATASTORE_TYPE=s3` (not a DB migration issue).

---

## 3. SQL execution order (staging restore)

```
1. pg_restore / psql from backup
2. Assessment queries (§4)
3. ensure_onboarding_table_5_15.sql
4. qa6_downgrade_6x_to_5_15_pre_migration.sql (STEPS 1–3 and 3b)
5. Deploy 5.15.1-custom stack to staging
6. If API/UAT start clean: UPDATE schema_migrations SET version = 113, dirty = false;
7. Smoke tests (OAuth, SAML, launches, widgets, dashboard list API)
8. Audit: SELECT id, name FROM project WHERE name <> lower(name);
```

**Do not run STEP 4 (version bump) until step 6 validation passes.**

**Production cutover (2026-06-16):** Steps 3–6 executed on live prod with post-cutover fixes for §2.6–2.8. See [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md).

---

## 4. Assessment queries (copy/paste)

```sql
SELECT version, dirty FROM schema_migrations;
SELECT pg_size_pretty(pg_database_size('reportportal'));
SELECT column_name FROM information_schema.columns
  WHERE table_schema = 'public' AND table_name = 'project'
  ORDER BY ordinal_position;
SELECT DISTINCT project_role::text FROM project_user ORDER BY 1;
SELECT COUNT(*) FROM groups;
SELECT to_regclass('public.onboarding');
SELECT DISTINCT widget_type FROM widget ORDER BY 1 LIMIT 30;
```

**QA6 baseline (2026-06-16):**

| Query | Result |
|-------|--------|
| `schema_migrations` | version=**1001**, dirty=**false** |
| DB size | **195 GB** |
| `onboarding` | missing |
| `project.creation_date` / `project_type` | missing |
| `project.organization_id` | present |
| `groups` | exists |

---

## 5. `schema_migrations` decision tree

```
version = 1001, dirty = false
        │
        ▼
Apply compatibility SQL (§3 steps 3–4)
        │
        ▼
Start 5.15.1-custom on STAGING
        │
   ┌────┴────┐
   │         │
 success   migration job tries to run 1001→112 and fails
   │         │
   ▼         ▼
SET version=113   Inspect golang-migrate logs; diff schema vs 5.15.1
dirty=false       against reportportal/migrations Git tag 5.15.1
                  Only then SET version=113
```

Use **113** (not 112) for this fork because [`113_test_stability_flakiness_widget`](.) is the repo’s highest marker.

---

## 6. Backup reference

| Item | Value |
|------|-------|
| GCS bucket | `gs://qa6-reportportal-videologs/db-backups/` |
| **Status** | **BLOCKED** — see §6.1 |
| Metadata file | `/tmp/rp_qa6_db_meta_20260616_070840.txt` on k8s master |
| PV | `pvc-30d91d54-d32b-41d9-91cb-d65df1666666` (200Gi GCE PD) |

### 6.1 Backup blockers (2026-06-16)

| Attempt | Result |
|---------|--------|
| Write to master `/tmp` (7.7Gi tmpfs) | **Failed** at ~7.2 GiB — `no space left on device` |
| Stream to GCS (`reportportal_qa6_20260616_081500.sql.gz`) | **Failed** — `pg_dump` died on `COPY public.clusters`; uploaded **250 MiB corrupt** partial (removed from GCS) |
| Root cause | Postgres PVC **100% full** — **196G / 197G used**, **803 MiB free** on `/bitnami/postgresql` |

`pg_dump` triggers checkpoints/WAL writes; with no headroom Postgres closes connections mid-dump.

### 6.2 Recommended backup path (choose one)

**Option A — Expand PVC then logical dump (preferred for migration)**

```bash
# Expand PVC (example — confirm change management):
kubectl patch pvc data-reportportal-postgresql-0 -n spr-ops \
  -p '{"spec":{"resources":{"requests":{"storage":"300Gi"}}}}'
# Wait for resize + pod filesystem grow (Bitnami chart may need restart)

TS=$(date +%Y%m%d_%H%M%S)
nohup bash -c "
  kubectl exec -n spr-ops reportportal-postgresql-0 -c postgresql -- \
    env PGPASSWORD=rppassword pg_dumpall -U postgres 2>>/root/rp_backup_\${TS}.log | \
  gzip -1 | gsutil cp - gs://qa6-reportportal-videologs/db-backups/reportportal_qa6_\${TS}.sql.gz
" &
```

**Option B — GCE persistent disk snapshot (fastest, no dump CPU load)**

Snapshot PD backing `pvc-30d91d54-d32b-41d9-91cb-d65df1666666` via GCP Console or:

```bash
# Resolve disk name from volumeHandle, then:
gcloud compute disks snapshot DISK_NAME --zone=ZONE \
  --snapshot-names=reportportal-qa6-pre-migration-YYYYMMDD
```

Restore snapshot to a larger disk for `pg_dump` off the hot path.

**Option C — Free space first (if retention policy allows)**

Run ReportPortal jobs clean / `VACUUM` during maintenance to reclaim space on the 200Gi volume, then retry Option A stream.

Verify after successful upload:

```bash
gsutil ls -l gs://qa6-reportportal-videologs/db-backups/reportportal_qa6_*.sql.gz
gsutil cp gs://qa6-reportportal-videologs/db-backups/FILE.sql.gz - | gzip -t
```

---

## 7. Image cutover (after DB validated on staging)

Update ArgoCD values from 6.0-custom tags to stable fork — see [`docs/helm/sprinklr-values.yaml`](helm/sprinklr-values.yaml) and [`QA6_PERFORMANCE_RECOMMENDATIONS.md`](QA6_PERFORMANCE_RECOMMENDATIONS.md).

Minimum image changes:

| Service | From (QA6) | To (stable fork) |
|---------|------------|------------------|
| API | `...:service-api-6.0-custom-widget-fix-1` | `reportportal/service-api:5.15.1-custom` |
| UI | `...:service-ui-6.0-custom-saml-4` | `reportportal/service-ui:5.15.2-custom` |
| UAT | `...:service-authorization-6.0-custom-1` | `5.15.0` or SAML-patched custom |
| Index | `...:service-index-6.0-custom` | `reportportal/service-index:5.15.0` |

Add API env: `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD=true`.

---

## 8. Rollback

1. Restore GCS backup to Postgres (or revert PVC snapshot if taken).
2. Redeploy previous 6.0-custom image tags via ArgoCD.
3. Confirm `schema_migrations` row matches pre-cutover backup (`version=1001`).

**Note:** GCS dump `reportportal_qa6_20260616_171437.sql.gz` is **truncated** — use GCE snapshot `reportportal-qa6-pre-log-purge-20260616-185507` for physical rollback.

---

## 9. Production cutover — executed 2026-06-16

**Status:** Complete. User confirmed production stable.

| Item | Result |
|------|--------|
| Images | `iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom`, `service-ui-5.15.2-custom` (amd64) |
| UAT/Index | Official `5.15.0` |
| `schema_migrations` | 113 |
| Post-cutover SQL | `owned_entity.locked`, `PremergeValidation` → lowercase |
| Env fix | `DATASTORE_TYPE=s3` |

Full debugging log: [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md).
