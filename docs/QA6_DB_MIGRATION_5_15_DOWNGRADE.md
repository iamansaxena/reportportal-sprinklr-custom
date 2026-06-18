# QA6 — database backup and migration to stable 5.15.1-custom

Guides recovery after QA6 was deployed on **6.0-custom** images while the stable fork targets **ReportPortal 26.0.2 / 5.15.1-custom**.

> **Production cutover executed 2026-06-16 — successful.** See [`QA6_PRODUCTION_CUTOVER_20260616.md`](QA6_PRODUCTION_CUTOVER_20260616.md) for full session log. Resume ongoing work via [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md).

**Do not run additional migration SQL on production without a verified backup and maintenance window.**

---

## 1. Current vs target

| Layer | QA6 production (surveyed) | Stable fork target |
|-------|---------------------------|-------------------|
| API | `service-api-6.0-custom-widget-fix-1` | `reportportal/service-api:5.15.1-custom` |
| UI | `service-ui-6.0-custom-saml-4` | `reportportal/service-ui:5.15.2-custom` |
| UAT | `service-authorization-6.0-custom-1` | official `5.15.0` or custom if SAML patches needed |
| Index | `service-index-6.0-custom` | official `5.15.0` |
| Jobs / Analyzer | `5.15.0` / `5.15.1` | same |
| Migrations image | `reportportal/migrations:5.15.1` (wait-for job) | `5.15.1` + optional `113` widget marker |
| Postgres | 16.6, 200Gi PVC | compatible |
| `schema_migrations` | **1001**, dirty=false (confirmed 2026-06-16) | align to **113** max in this repo after schema verified |

---

## 2. Backup procedure (QA6)

### 2.1 Full logical backup

**Stream-to-GCS uses no master local disk for the dump** — only an in-memory pipe (`pg_dumpall | gzip | gsutil cp -`). A small log file goes to `/root/rp_backup_*.log`. Do **not** redirect output to `/tmp` (7.7 GiB tmpfs) or `/root` (30 GiB disk, too small for ~195 GB DB).

**Blocker (2026-06-16):** Postgres PVC is **~100% full** (196G/197G). `pg_dump` fails when Postgres runs out of WAL/checkpoint space — expand PVC or snapshot PD **before** retrying. See [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md) §Backup.

**Recommended — stream to GCS (no dump file on master):**

```bash
TS=$(date +%Y%m%d_%H%M%S)
BACKUP="reportportal_qa6_${TS}.sql.gz"
LOG="/root/rp_backup_${TS}.log"

nohup bash -c "
  kubectl exec -n spr-ops reportportal-postgresql-0 -c postgresql -- \
    env PGPASSWORD=rppassword pg_dumpall -U postgres 2>>${LOG} | \
  gzip -1 | \
  gsutil -q cp - gs://qa6-reportportal-videologs/db-backups/${BACKUP} 2>>${LOG}
  echo DONE exit=\$? at \$(date) >> ${LOG}
" > /dev/null 2>&1 &

tail -f ${LOG}
```

Collect metadata **before** backup (separate lightweight query — does not need dump disk):

```bash
kubectl exec -n spr-ops reportportal-postgresql-0 -c postgresql -- \
  env PGPASSWORD=rppassword psql -U postgres -d reportportal -c \
  "SELECT version, dirty FROM schema_migrations;"
```

Also capture: DB size, `onboarding`, `project` columns, role enums, widget types — see [`QA6_MIGRATION_SPECIFIC_CHANGES.md`](QA6_MIGRATION_SPECIFIC_CHANGES.md) §4.

### 2.2 Upload to GCS

Target bucket: **`gs://qa6-reportportal-videologs/db-backups/`**

When using the stream method above, upload happens inline. Otherwise:

```bash
gsutil cp /root/reportportal_qa6_*.sql.gz gs://qa6-reportportal-videologs/db-backups/
```

`gsutil` is available on the QA6 k8s master with write access to the bucket.

### 2.3 Verify backup

```bash
gzip -t reportportal_qa6_*.sql.gz
zcat reportportal_qa6_*.sql.gz | head -50
zcat reportportal_qa6_*.sql.gz | grep -m1 schema_migrations
```

Record file size, timestamp, and `schema_migrations` row in change ticket.

---

## 3. Pre-migration assessment (on backup restore to staging)

Restore backup to an isolated Postgres instance, then run:

```sql
SELECT version, dirty FROM schema_migrations;
SELECT pg_size_pretty(pg_database_size('reportportal'));
SELECT column_name FROM information_schema.columns WHERE table_name = 'project' ORDER BY 1;
SELECT DISTINCT role FROM project_user LIMIT 20;
SELECT DISTINCT widget_type FROM widget ORDER BY 1;
SELECT to_regclass('public.onboarding');
SELECT to_regclass('public.groups');
```

Compare `schema_migrations.version` against:

- Official `reportportal/migrations:5.15.1` → max **112**
- This repo → max **113** (`113_test_stability_flakiness_widget` — no DDL, app-level widget type only)

If version is **> 113** or a custom TMS value (e.g. **1001**), do **not** blindly set version — identify which migration files were applied on 6.0.

---

## 4. Compatibility SQL (staging first)

Use [`docs/sql/qa6_downgrade_6x_to_5_15_pre_migration.sql`](../sql/qa6_downgrade_6x_to_5_15_pre_migration.sql) after restore to staging.

It composes existing fixes:

| Script | Purpose |
|--------|---------|
| `fix_project_columns_for_5_15_uat.sql` | UAT `creation_date` / `project_type` |
| `ensure_onboarding_table_5_15.sql` | Missing `onboarding` table |
| `fix_6x_editor_viewer_project_roles.sql` | EDITOR/VIEWER → MEMBER/CUSTOMER for 5.15 UAT |
| `fix_local_api_and_migrations.sql` | `schema_migrations` alignment (adjust version after assessment) |

**Order:**

1. Stop API/UAT/Jobs (keep Postgres up).
2. Restore backup to staging OR snapshot PVC.
3. Run assessment queries (§3).
4. Apply compatibility SQL where gaps confirmed.
5. Deploy **5.15.1-custom** images to staging.
6. Set `schema_migrations` to **113**, `dirty=false` only if golang-migrate and `\d` inspection confirm schema matches.
7. Smoke: OAuth login, launch list, widget multilevel API, SAML if used.

---

## 5. Production cutover checklist

1. Announce maintenance window.
2. Scale API/UI/UAT to 0 (or single replica read-only if available).
3. Take **second** `pg_dumpall` immediately before changes.
4. Upload to `gs://qa6-reportportal-videologs/db-backups/` with `-pre-cutover` suffix.
5. Apply compatibility SQL (if pre-validated on staging).
6. Update ArgoCD / Helm values to stable custom images (see [`docs/helm/sprinklr-values.yaml`](helm/sprinklr-values.yaml) — adjust registry).
7. Set `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD=true` on API.
8. Roll pods; wait ~70s for API readiness.
9. Post-deploy checks from [`PRODUCTION_DEPLOYMENT.md`](PRODUCTION_DEPLOYMENT.md) §6.

---

## 6. Rollback

1. Scale down new pods.
2. Restore pre-cutover `.sql.gz` to Postgres OR revert PVC snapshot.
3. Redeploy previous 6.0-custom image tags via ArgoCD.
4. Restore previous `schema_migrations` row from backup metadata file.

---

## 7. Backup and assessment status

| Item | Value |
|------|-------|
| Backup file | **Not completed** — blocked by full Postgres PVC |
| Backup method | Stream `pg_dumpall \| gzip \| gsutil cp -` (correct approach once disk has headroom) |
| Failed attempts | `/tmp` tmpfs full (~7.2 GiB); GCS stream failed on `clusters` COPY (250 MiB corrupt partial removed) |
| Postgres PVC | **196G / 197G used (100%)** — only ~803 MiB free |
| `schema_migrations.version` | **1001**, dirty=**false** |
| DB size | **195 GB** (`test_item` ~103G, `log` ~74G) |
| GCS upload status | **Pending** — expand PVC, snapshot PD, or free space first |

QA6-specific schema deltas and SQL order: [`QA6_MIGRATION_SPECIFIC_CHANGES.md`](QA6_MIGRATION_SPECIFIC_CHANGES.md) §6.
