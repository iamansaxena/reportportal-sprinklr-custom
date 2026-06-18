# QA6 production cutover — 6.0-custom → 5.15.1-custom / 5.15.2-custom

**Date:** 2026-06-16  
**Environment:** QA6 GKE (`spr-ops`), URL `https://reportportal.sprinklr.com`  
**Outcome:** **Successful** — login (SAML + manual), dashboards, and custom widget stack verified working.

This document captures the full context, timeline, debugging steps, and final production state for the cutover session. For ongoing continuity, see [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md).

---

## 1. Goal

| Before | After |
|--------|-------|
| ReportPortal **6.0-custom** (API/UI/UAT/Index) deployed by mistake | Stable fork **5.15.1-custom API** + **5.15.2-custom UI** (Test Stability / multilevel widgets) |
| `schema_migrations` = **1001** (6.x custom) | **113** (5.15.1 + fork widget marker) |
| Jobs/Analyzer already on 5.15.x | Unchanged |

User priority: **get widget changes to production**; acceptable to revert DB to pre-purge state if needed (GCE snapshot available).

---

## 2. Pre-cutover context (same week)

### 2.1 Disk / Postgres crisis

- Postgres PVC was **~100% full** (~196G / 200Gi). Postgres entered **CrashLoopBackOff** (`No space left on device` on `postmaster.pid`).
- **14-day log purge** executed: `job.keepLogs=1209600` on 176 projects; batch DELETE scripts on master after mega-DELETE OOM.
- Result: `logs_older_14d = 0`, ~31M logs remain; **`log` table still ~74 GiB physical** (bloat — no `VACUUM FULL` without headroom).
- **PVC expanded** `200Gi → 300Gi` (StorageClass `standard`, `allowVolumeExpansion: true`). Post-expand: ~296G total, ~197G used, ~99G free.
- **GCE snapshot** (rollback): `reportportal-qa6-pre-log-purge-20260616-185507` (PD `pvc-30d91d54-d32b-41d9-91cb-d65df1666666`, zone `asia-south1-b`).

### 2.2 Backup status

| Artifact | Status |
|----------|--------|
| GCS `reportportal_qa6_20260616_171437.sql.gz` | Upload exit=0, ~4.61 GiB — **truncated mid-dump** (no footer). **Not valid for full restore.** |
| GCE PD snapshot | Valid physical rollback |

### 2.3 Partial project purge (not completed)

Script `/root/rp_purge_projects_25_200.py` on master — user-approved wipe of launches/logs for projects **25** and **200**. Stalled at 0 PVC free before expand. Project **200** (`PremergeValidation`) retained row in `project` table; data partially deleted.

---

## 3. Cutover execution

### 3.1 Custom images (Docker Hub)

Registry: `iamansaxena/reportportal-custom-sprinklr`

| Tag | Build method |
|-----|--------------|
| `service-api-5.15.1-custom` | Host Gradle `bootJar` + `Dockerfile.service-api.local-jar` |
| `service-ui-5.15.2-custom` | Host `npm run build` + `service-ui/Dockerfile.prebuilt` |

**Critical:** Images must be built for **`linux/amd64`** (GKE nodes). Mac ARM64 builds cause `exec format error`.

```bash
# API
cd service-api && JAVA_HOME=$(/usr/libexec/java_home -v 21) ./gradlew bootJar -x test -Dorg.gradle.project.version=5.15.1-custom
cd .. && docker buildx build --platform linux/amd64 -f Dockerfile.service-api.local-jar \
  -t iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom --push .

# UI
docker buildx build --platform linux/amd64 -f service-ui/Dockerfile.prebuilt \
  --build-arg APP_VERSION=5.15.2-custom \
  -t iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom --push service-ui
```

UAT/Index use official multi-arch images: `reportportal/service-authorization:5.15.0`, `reportportal/service-index:5.15.0`.

### 3.2 Database SQL (applied on prod)

Order executed:

1. [`docs/sql/qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) — steps 1, 3 (project columns, role enum fixes)
2. [`docs/sql/ensure_onboarding_table_5_15.sql`](sql/ensure_onboarding_table_5_15.sql)
3. `UPDATE schema_migrations SET version = 113, dirty = false;`

**Note:** Setting `schema_migrations = 113` **without** running golang-migrate caused missing DDL from official migration **112** (see §4.4).

### 3.3 Kubernetes rollout

Container names (not deployment names): `api`, `ui`, `uat`, `index`.

```bash
kubectl set image deploy/reportportal-api -n spr-ops \
  api=iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom
kubectl set image deploy/reportportal-ui -n spr-ops \
  ui=iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom
kubectl set image deploy/reportportal-uat -n spr-ops \
  uat=reportportal/service-authorization:5.15.0
kubectl set image deploy/reportportal-index -n spr-ops \
  index=reportportal/service-index:5.15.0

kubectl set env deploy/reportportal-api -n spr-ops RP_ENVIRONMENT_VARIABLE_HISTORY_OLD=true
kubectl rollout restart deploy/reportportal-api deploy/reportportal-ui deploy/reportportal-uat deploy/reportportal-index -n spr-ops
```

Access: bastion `access.qa6.spr-ops.com` → master `10.56.32.75` → `sudo kubectl -n spr-ops ...`

---

## 4. Issues encountered and fixes (debugging log)

### 4.1 `exec format error` — wrong CPU architecture

| | |
|--|--|
| **Symptom** | New pods CrashLoopBackOff: `exec /docker-entrypoint.sh: exec format error` |
| **Cause** | Images pushed from Mac as **arm64**; GKE nodes are **amd64** |
| **Diagnosis** | `docker inspect` locally showed `arm64`; old 6.0 pods still Running while new RS crashed |
| **Fix** | Rebuild with `docker buildx build --platform linux/amd64 ... --push` |
| **Source** | Deployment mistake — not migration-related |

---

### 4.2 API/UAT startup — `DataStore` bean missing

| | |
|--|--|
| **Symptom** | `No qualifying bean of type '...DataStore' available` |
| **Cause** | Deployments had `DATASTORE_TYPE=aws-s3` (6.0 Helm value). **5.15 code** activates S3 store only when `datastore.type=s3` (`DATASTORE_TYPE=s3`) |
| **Fix** | `kubectl set env deploy/reportportal-api deploy/reportportal-uat -n spr-ops DATASTORE_TYPE=s3` |
| **Source** | **6.0 prod config** + version mismatch — not migration SQL |

---

### 4.3 Login redirect — `Project 'premergevalidation' not found` (4040)

| | |
|--|--|
| **Symptom** | After SAML/manual login, blank UI; network shows 4040 on project fetch |
| **Cause** | 5.15 API normalizes project names to **lowercase** (`EntityUtils.normalizeId`). DB row was **`PremergeValidation`** (mixed case from 6.x). Postgres `name` comparison is case-sensitive |
| **Diagnosis** | `SELECT id, name FROM project WHERE id=200` → `PremergeValidation`; only **one** mixed-case project in entire DB |
| **Fix** | `UPDATE project SET name = lower(name) WHERE id = 200;` → `premergevalidation` |
| **Source** | **6.x data convention** — not our downgrade SQL. User workaround: navigate to `default_personal` then switch project |

---

### 4.4 Dashboard API — `owned_entity.locked does not exist` (5000)

| | |
|--|--|
| **Symptom** | Dashboard list API fails with SQL referencing `owned_entity.locked` |
| **Cause** | **Official migration 112** (`112_lock_dashboard.up.sql`) adds `owned_entity.locked BOOLEAN DEFAULT FALSE`. We set `schema_migrations = 113` manually, so golang-migrate **never applied** migration 112 on this 6.0 schema |
| **Our downgrade script** | Did **not** include this column (focused on project/onboarding/roles) |
| **Fix** | `ALTER TABLE owned_entity ADD COLUMN IF NOT EXISTS locked BOOLEAN DEFAULT FALSE;` |
| **Prevention** | Added **STEP 3b** to [`qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) |
| **Source** | **Skipped official migration 112** due to manual `schema_migrations` bump — not a bug in migration 113 |

**Rule for future downgrades:** When jumping from 6.x `schema_migrations=1001` to 113, either:

- Run golang-migrate against a staging restore and diff schema, **or**
- Explicitly apply missing official migrations **108–112** before setting version 113.

---

## 5. Final production state (verified working)

| Component | Image / setting | Replicas |
|-----------|-----------------|----------|
| API | `iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom` | 2/2 |
| UI | `iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom` | 2/2 |
| UAT | `reportportal/service-authorization:5.15.0` | 2/2 |
| Index | `reportportal/service-index:5.15.0` | 1/1 |
| Jobs / Analyzer | `5.15.0` / `5.15.1` | unchanged |
| Postgres PVC | **300Gi** | Running |
| `schema_migrations` | **113**, dirty=**false** | |
| `DATASTORE_TYPE` (API/UAT) | **s3** | |
| `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD` (API) | **true** | |
| UI buildInfo | **5.15.2-custom** | |

**Health checks:** `/api/health`, `/ui/health`, `/uat/health` → **200**.

**User confirmation:** Production working smoothly after dashboard fix (login + dashboards + widgets).

---

## 6. Post-cutover verification checklist

Use after any redeploy or ArgoCD sync:

```bash
# Pods
kubectl get pods -n spr-ops | grep -E 'reportportal-(api|ui|uat|index|postgresql|jobs)'

# Images
kubectl get deploy -n spr-ops reportportal-api reportportal-ui -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.template.spec.containers[0].image}{"\n"}{end}'

# Public health
curl -s -o /dev/null -w "%{http_code}\n" https://reportportal.sprinklr.com/api/health
curl -s -o /dev/null -w "%{http_code}\n" https://reportportal.sprinklr.com/ui/health
curl -s -o /dev/null -w "%{http_code}\n" https://reportportal.sprinklr.com/uat/health

# DB schema spot-checks
kubectl exec -n spr-ops reportportal-postgresql-0 -c postgresql -- \
  env PGPASSWORD=rppassword psql -U postgres -d reportportal -c \
  "SELECT version, dirty FROM schema_migrations;
   SELECT column_name FROM information_schema.columns WHERE table_name='owned_entity';
   SELECT id, name FROM project WHERE name <> lower(name);"
```

**Functional smoke:**

1. SAML and manual login
2. Open project dashboard (no 5000 on dashboard API)
3. Add/open **Test Stability** widget
4. `/api/organizations/searches` with valid token (not 500)

---

## 7. Rollback options

| Method | When to use |
|--------|-------------|
| GCE snapshot `reportportal-qa6-pre-log-purge-20260616-185507` | Full PD rollback to pre-purge / pre-cutover physical state |
| Revert kubectl images to 6.0-custom tags | App-only rollback (DB may be incompatible if schema changed) |
| GCS `reportportal_qa6_20260616_171437.sql.gz` | **Do not use** — truncated dump |

---

## 8. Remaining / follow-up items

| Item | Priority | Notes |
|------|----------|-------|
| **Helm MR → SRE-869** | High | [!2588](https://prod-gitlab.sprinklr.com/itops/spr-helm-charts/-/merge_requests/2588) — `env/qa6-values.yaml`, analyzer `replicaCount` 10+15; merge then user ArgoCD sync from `SRE-869` |
| **Logical backup to GCS** | Medium | Retry stream `pg_dumpall` now that PVC has ~99Gi free |
| **`VACUUM FULL` on `log`** | Low | Reclaim ~74Gi bloat when maintenance window allows |
| **Finish project 25/200 purge** | Optional | Partially run; user may not need if prod stable |
| **Mixed-case project audit** | Done | Only id=200 was affected; fixed |
| **Custom UAT for SAML** | Monitor | Stock 5.15.0 UAT working post-cutover; watch SAML edge cases |

---

## 9. Related docs and SQL

| Doc / script | Purpose |
|--------------|---------|
| [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md) | Live continuity log |
| [`QA6_DB_MIGRATION_5_15_DOWNGRADE.md`](QA6_DB_MIGRATION_5_15_DOWNGRADE.md) | Full migration runbook |
| [`QA6_MIGRATION_SPECIFIC_CHANGES.md`](QA6_MIGRATION_SPECIFIC_CHANGES.md) | Schema gap catalog |
| [`sql/qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) | Compatibility SQL (+ STEP 3b `owned_entity.locked`) |
| [`sql/ensure_onboarding_table_5_15.sql`](sql/ensure_onboarding_table_5_15.sql) | Onboarding table |
| [`docs/helm/sprinklr-values.yaml`](helm/sprinklr-values.yaml) | Target Helm values |
| [`PRODUCTION_DEPLOYMENT.md`](PRODUCTION_DEPLOYMENT.md) | General deploy guide |

---

## 10. Changelog

| Date | Event |
|------|-------|
| 2026-06-16 | 14-day log purge; Postgres PVC expand; truncated GCS backup |
| 2026-06-16 | Production cutover: images, migration SQL, `schema_migrations=113` |
| 2026-06-16 | Fixed: amd64 images, `DATASTORE_TYPE=s3`, project name lowercase, `owned_entity.locked` |
| 2026-06-16 | **Production confirmed stable** by user |
| 2026-06-17 | Helm MR !2588 opened in spr-helm-charts (`env/qa6-values.yaml`) |
