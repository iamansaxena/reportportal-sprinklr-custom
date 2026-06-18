# QA6 ReportPortal — production architecture (read-only survey)

**Survey date:** 2026-06-16  
**Handoff / continuity:** [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md)  
**Cluster:** `qa6-selenium-gke-k8s-master-2-b` (10.56.32.75) via bastion `access.qa6.spr-ops.com`  
**Namespace:** `spr-ops`  
**ArgoCD app:** `qa6-selenium-gke-reportportal`  
**Helm chart label:** `reportportal-25.7.3`

Raw discovery dump (sanitized copy): collected on master at `/tmp/rp_qa6_discovery.txt` during survey.

---

## URLs / ingress

| Host | Ingress | Purpose |
|------|---------|---------|
| `reportportal.sprinklr.com` | GCE external (`reportportal-gateway-ingress`) | Public UI/API |
| `reportportal-int.sprinklr.com` | `ingress-nginx-internal` | Internal access |

Paths: `/` → index, `/ui` → UI, `/api` → API, `/uat` → authorization.

---

## Workloads (spr-ops)

| Component | Kind | Replicas | Image (live) |
|-----------|------|----------|--------------|
| API | Deployment | 2 (HPA 2–5) | `iamansaxena/reportportal-custom-sprinklr:service-api-6.0-custom-widget-fix-1` + `busybox` audit sidecar |
| UI | Deployment | 2 (HPA 2–5) | `iamansaxena/reportportal-custom-sprinklr:service-ui-6.0-custom-saml-4` |
| UAT | Deployment | 2 (HPA 2–5) | `iamansaxena/reportportal-custom-sprinklr:service-authorization-6.0-custom-1` |
| Index | Deployment | 1 | `iamansaxena/reportportal-custom-sprinklr:service-index-6.0-custom` |
| Jobs | Deployment | 1 | `reportportal/service-jobs:5.15.0` |
| Analyzer | StatefulSet | **10** | `reportportal/service-auto-analyzer:5.15.1` |
| Analyzer train | StatefulSet | **15** | `reportportal/service-auto-analyzer:5.15.1` |
| PostgreSQL | StatefulSet | 1 | `iamansaxena/reportportal-custom-sprinklr:bitnamilegacy-postgresql-16.6.0-debian-12-r2` (mirrored; was `docker.io/bitnamilegacy/...`) |
| RabbitMQ | StatefulSet | 1 | `bitnamilegacy/rabbitmq:3.13.7-debian-12-r5` (GCP AR mirror) |

**Target fork (stable workspace):** `reportportal/service-api:5.15.1-custom`, `reportportal/service-ui:5.15.2-custom` — see [`PRODUCTION_DEPLOYMENT.md`](PRODUCTION_DEPLOYMENT.md).

---

## Storage

| PVC | Size | Notes |
|-----|------|-------|
| `data-reportportal-postgresql-0` | **200Gi** | **~100% full** (803 MiB free, 2026-06-16) — expand or snapshot before backup |
| `data-reportportal-rabbitmq-0` | 8Gi | Single broker |

**Object storage:** `DATASTORE_TYPE=aws-s3`, bucket `qa6-reportportal-bucket`, region `us-standard`, `RP_FEATURE_FLAGS=singleBucket`. Workload identity via `GCP_OAUTH_AUD=qa6-reportportal-gsa` + AWS role `spr-qa6-reportportal-s3-role`.

---

## PostgreSQL

| Setting | Value |
|---------|-------|
| Image | PostgreSQL **16.6** (Bitnami legacy chart 15.5.38) |
| Service | `reportportal-postgresql.spr-ops.svc.cluster.local:5432` |
| DB / user | `reportportal` / `postgres` |
| Password (from API env) | `rppassword` |
| Resources | requests **16Gi**, limits **28Gi** memory |
| Metrics | postgres-exporter sidecar |

---

## Key API environment (live)

| Variable | Value | Notes |
|----------|-------|-------|
| `JAVA_OPTS` | G1GC, MinRAM 60%, MaxRAM 80% | |
| `REPORTING_QUEUES_COUNT` | 10 | |
| `REPORTING_CONSUMER_PREFETCHCOUNT` | **3** (live; chart default was 10) | |
| `COM_TA_REPORTPORTAL_JOB_LOAD_PLUGINS_CRON` | **PT10S** | Very frequent plugin scan |
| `MANAGEMENT_HEALTH_ELASTICSEARCH_ENABLED` | false | No embedded OpenSearch health |
| `RP_DB_*` | cluster DNS + rppassword | |
| Migrations init | `reportportal/k8s-wait-for` waits on `reportportal-migrations` job | |

---

## Version mismatch (important)

Production runs **6.0-custom** application images on chart **25.7.3**, while Jobs/Analyzer remain **5.15.x**. The stable fork targets **26.0.2 / 5.15.1-custom** stack.

Downgrade / realignment requires **full DB backup** and controlled schema compatibility — see [`QA6_DB_MIGRATION_5_15_DOWNGRADE.md`](QA6_DB_MIGRATION_5_15_DOWNGRADE.md) and [`QA6_MIGRATION_SPECIFIC_CHANGES.md`](QA6_MIGRATION_SPECIFIC_CHANGES.md).

---

## Related docs

- [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md) — **start here** for current state and next steps
- [`QA6_DB_MIGRATION_5_15_DOWNGRADE.md`](QA6_DB_MIGRATION_5_15_DOWNGRADE.md)
- [`QA6_MIGRATION_SPECIFIC_CHANGES.md`](QA6_MIGRATION_SPECIFIC_CHANGES.md)
- [`QA6_PERFORMANCE_RECOMMENDATIONS.md`](QA6_PERFORMANCE_RECOMMENDATIONS.md)
- [`PRODUCTION_SETUP_ISSUES_AND_FIXES.md`](PRODUCTION_SETUP_ISSUES_AND_FIXES.md)
