# QA6 ReportPortal — session handoff / continuity log

**Purpose:** Single place to resume work after context loss. Update this file at the end of each QA6 prod session.

**Last updated:** 2026-06-17 (CHC drill-down loading fix — UI image pushed, rollout pending on master)  
**Status:** **Production cutover complete** · API `5.15.1-custom` live · UI `5.15.2-custom` **new digest pushed** — restart `reportportal-ui` on master to pick up CHC fix

**Full cutover narrative:** [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md) — context, timeline, every bug + fix.

---

## Current production state

| Layer | Value |
|-------|-------|
| URL | `https://reportportal.sprinklr.com` |
| API | `iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom` (amd64) |
| UI | `iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom` (amd64) — **CHC drill-down fix** deployed 2026-06-17 |
| UAT | `reportportal/service-authorization:5.15.0` |
| Index | `reportportal/service-index:5.15.0` |
| Jobs / Analyzer | `5.15.0` / `5.15.1` (unchanged) |
| `schema_migrations` | **113**, dirty=**false** |
| Postgres PVC | **300Gi** (~99Gi free post-expand) |
| `DATASTORE_TYPE` (API/UAT) | **s3** (was `aws-s3` on 6.0) |
| `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD` | **true** on API |
| Health | `/api/health`, `/ui/health`, `/uat/health` → **200** |

ArgoCD app: `qa6-selenium-gke-reportportal` — tracks **`SRE-869`** on [`spr-helm-charts`](https://prod-gitlab.sprinklr.com/itops/spr-helm-charts).

**Helm MR (pending merge):** [!2588](https://prod-gitlab.sprinklr.com/itops/spr-helm-charts/-/merge_requests/2588) — branch `SRE-869-qa6-rp-515-custom` → `SRE-869`. Adds `charts/reportportal/env/qa6-values.yaml` (custom images, S3 storage, **mirrored Postgres** tags, analyzer 10+15, 300Gi PVC). Doc copy: [`docs/helm/qa6-values.yaml`](helm/qa6-values.yaml). After merge, ensure ArgoCD `helm.valueFiles` includes `env/qa6-values.yaml`, then **you** sync when ready.

---

## What we accomplished

1. **14-day log purge** — `logs_older_14d=0`; physical `log` table still ~74Gi (bloat).
2. **Postgres recovery** — PVC 200Gi→300Gi after disk-full CrashLoop.
3. **6.0 → 5.15 cutover** — custom widget stack deployed to production.
4. **Post-cutover fixes** — amd64 images, `DATASTORE_TYPE`, project name case, `owned_entity.locked`.

---

## Cutover debugging summary (quick reference)

| # | Error | Root cause | Fix |
|---|-------|------------|-----|
| 1 | `exec format error` | Mac **arm64** images on **amd64** GKE | `docker buildx --platform linux/amd64 --push` |
| 2 | `DataStore` bean missing | `DATASTORE_TYPE=aws-s3` (6.0) vs **s3** (5.15) | `kubectl set env ... DATASTORE_TYPE=s3` |
| 3 | 4040 `premergevalidation` not found | DB name **`PremergeValidation`** vs API lowercase lookup | `UPDATE project SET name=lower(name) WHERE id=200` |
| 4 | 5000 `owned_entity.locked` missing | Manual `schema_migrations=113` skipped **official migration 112** | `ALTER TABLE owned_entity ADD COLUMN locked BOOLEAN DEFAULT FALSE` |

Details: [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md) §4.

---

## Access path

```
ssh -o 'PubkeyAcceptedKeyTypes +ssh-rsa' amanmohan@access.qa6.spr-ops.com   # bastion (key)
ssh amanmohan@10.56.32.75                                                    # k8s master (password)
sudo kubectl -n spr-ops ...
```

Password auth on inner hop; use `sshpass` + ProxyCommand from workstation.

| Resource | Value |
|----------|-------|
| Namespace | `spr-ops` |
| Postgres pod | `reportportal-postgresql-0` |
| DB / user / pass | `reportportal` / `postgres` / `rppassword` |
| Active PVC | `data-reportportal-postgresql-0` → PV `pvc-30d91d54-d32b-41d9-91cb-d65df1666666` (**300Gi**) |
| GCS bucket | `gs://qa6-reportportal-videologs` |
| Rollback snapshot | `reportportal-qa6-pre-log-purge-20260616-185507` (zone `asia-south1-b`) |

---

## Backup status

| Artifact | Status |
|----------|--------|
| GCE PD snapshot | **Valid** — pre-log-purge rollback |
| GCS `reportportal_qa6_20260616_171437.sql.gz` | **Invalid** — truncated mid-dump (~4.61 GiB). Do not restore. |
| Stream-to-GCS retry | **Deferred** — now feasible with ~99Gi PVC headroom |

Stream command (when needed): see [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md) or §Backup below.

---

## DB schema applied on prod (cutover)

| Change | Script / source |
|--------|-----------------|
| `project.creation_date`, `project_type` | `qa6_downgrade_6x_to_5_15_pre_migration.sql` STEP 1 |
| `onboarding` table | `ensure_onboarding_table_5_15.sql` |
| EDITOR/VIEWER → MEMBER/CUSTOMER | `qa6_downgrade_6x_to_5_15_pre_migration.sql` STEP 3 |
| `owned_entity.locked` | Official migration **112** (applied manually post-cutover; now STEP 3b in downgrade SQL) |
| `project.name` lowercase (id=200) | Ad-hoc fix for PremergeValidation |
| `schema_migrations = 113` | Manual UPDATE after SQL |

6.x objects left in place: `organization_id`, `groups`, `groups_projects` — services ignore unused columns/tables.

---

## Ready-to-run backup (post-cutover)

```bash
TS=$(date +%Y%m%d_%H%M%S)
BACKUP="reportportal_qa6_${TS}.sql.gz"
LOG="/root/rp_backup_${TS}.log"
echo "Starting ${BACKUP} at $(date)" > "${LOG}"

nohup bash -c "
  kubectl exec -n spr-ops reportportal-postgresql-0 -c postgresql -- \
    env PGPASSWORD=rppassword pg_dumpall -U postgres 2>>${LOG} | \
  gzip -1 | \
  gsutil -q cp - gs://qa6-reportportal-videologs/db-backups/${BACKUP} 2>>${LOG}
  echo DONE exit=\$? at \$(date) >> ${LOG}
" > /dev/null 2>&1 &

tail -f "${LOG}"
```

Verify: `gzip -t` on download; grep `PostgreSQL database cluster dump complete` in tail.

---

## CHC drill-down fix (2026-06-17)

**Problem:** Third CHC drill level could show previous-level buckets (breadcrumb ahead of content) due to split `setState` / early `isLoading: false`.

**Fix:** `componentHealthCheck.jsx` + `componentHealthCheckTable.jsx` — atomic `isLoading: true` with breadcrumb update; spinner clears only when parent `widget` prop changes.

**Image pushed (amd64):** `iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom`  
**Digest:** `sha256:bc4f8ad30d36c728f832b9908cf2154dfc849837135ff2ad4d3d3979c7ddeb26`  
**Status:** UI rollout complete on QA6 (2/2 pods). Bundle `main.app.74535197.js`.

---

## Postgres ImagePullBackOff (2026-06-17)

**Symptom:** `reportportal-postgresql-0` ImagePullBackOff → API/UAT CrashLoop (connection refused to Postgres).

**Cause:** GKE `mirror.gcr.io` returns **403** pulling `docker.io/bitnamilegacy/postgresql` and `postgres-exporter`.

**Fix:** Mirror to `iamansaxena/reportportal-custom-sprinklr:bitnamilegacy-postgresql-*` (see `./scripts/push-postgres-prod-images.sh`). Patched in Helm MR !2588 `env/qa6-values.yaml` under `postgresql.image` + `postgresql.metrics.image`.

**Emergency kubectl:** see [`PRODUCTION_DEPLOYMENT.md`](PRODUCTION_DEPLOYMENT.md) §4.

---

## Open items

- [ ] **Merge Helm MR !2588** into `SRE-869`, then ArgoCD sync (user-owned) with `env/qa6-values.yaml` — includes Postgres mirror + UI pullPolicy
- [ ] **Confirm Postgres 2/2** after mirror patch (if not already applied via kubectl)
- [ ] **Verified GCS logical backup** post-cutover (PVC headroom now available)
- [ ] **`VACUUM FULL` / REINDEX** on `log` when maintenance window allows (~74Gi reclaim potential)
- [ ] Optional: finish project 25/200 data purge (`/root/rp_purge_projects_25_200.py`)
- [ ] Optional: orphan Released PV cost review

---

## Doc index

1. **This file** — current state / quick reference
2. [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md) — **full cutover + debugging log**
3. [`QA6_PRODUCTION_ARCHITECTURE.md`](QA6_PRODUCTION_ARCHITECTURE.md) — infra layout
4. [`QA6_MIGRATION_SPECIFIC_CHANGES.md`](QA6_MIGRATION_SPECIFIC_CHANGES.md) — schema gaps
5. [`QA6_DB_MIGRATION_5_15_DOWNGRADE.md`](QA6_DB_MIGRATION_5_15_DOWNGRADE.md) — migration runbook
6. [`sql/qa6_downgrade_6x_to_5_15_pre_migration.sql`](sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) — compatibility SQL

---

## Changelog

| Date | Update |
|------|--------|
| 2026-06-16 | Initial prod survey; backup attempts failed (full PVC) |
| 2026-06-16 | 14-day log purge; GCE snapshot; truncated GCS dump |
| 2026-06-16 | Postgres PVC 200→300Gi; migration SQL + image cutover executed |
| 2026-06-16 | Fixed amd64, DATASTORE_TYPE, project case, owned_entity.locked — **prod stable** |
| 2026-06-17 | Helm MR !2588: `env/qa6-values.yaml`, analyzer replicaCount, 10+15 analyzers |
