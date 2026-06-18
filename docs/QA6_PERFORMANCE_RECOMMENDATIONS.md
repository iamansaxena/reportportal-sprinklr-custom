# QA6 ReportPortal — performance recommendations

Based on read-only survey of `spr-ops` namespace, 2026-06-16. **Proposals only** — no production changes were applied.

---

## Executive summary

QA6 is scaled for heavy analyzer throughput (10 analyzers + 15 trainers) while core services run **6.0-custom** images with aggressive plugin polling. Largest wins are likely: **reduce analyzer fleet right-sizing**, **relax plugin cron**, **tune reporting prefetch/queues**, and **align on stable 5.15.1-custom** to remove 6.x/5.15 mismatch overhead.

---

## 1. Analyzer fleet (highest cost)

| Current | Observation |
|---------|-------------|
| 10× `reportportal-analyzer` | Each **12Gi** memory request/limit |
| 15× `reportportal-analyzer-train` | Same image, separate STS |

**Recommendations:**

- Profile analyzer CPU/memory via Prometheus (`reportportal-api` and analyzer pods expose metrics).
- If queue depth is routinely low, reduce replicas (e.g. analyzer **4–6**, train **2–4**) and use HPA on analyzer queue length if chart supports it.
- Consider **single** train StatefulSet or disable train pods outside business hours (KEDA/cron scale-to-zero) — 15 train pods × 12Gi ≈ **180Gi** reserved memory.

---

## 2. API tier

| Setting | Current | Recommendation |
|---------|---------|----------------|
| Replicas | 2 (HPA max 5) | Keep 2 unless p95 latency high; HPA at 59% memory suggests headroom |
| CPU/memory | 2–4 CPU, 4–6Gi | Adequate; avoid raising unless GC pressure in logs |
| `COM_TA_REPORTPORTAL_JOB_LOAD_PLUGINS_CRON` | **PT10S** | Change to **PT5M** or **PT1H** unless plugins change frequently — reduces S3/API load |
| `REPORTING_CONSUMER_PREFETCHCOUNT` | 3 | If launch ingest backlog grows, test **5–10**; if memory spikes, keep 3 |
| `REPORTING_QUEUES_COUNT` | 10 | Align with RabbitMQ queue sharding; document queue count vs consumer threads |
| `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD` | not set | Set **`true`** when on 5.15.1-custom — cheaper history queries, less hash churn |

**Add after image alignment:**

```yaml
serviceapi:
  extraEnvs:
    - name: RP_ENVIRONMENT_VARIABLE_HISTORY_OLD
      value: "true"
```

---

## 3. PostgreSQL (200Gi, 16–28Gi RAM)

| Risk | Recommendation |
|------|----------------|
| **PVC ~100% full (196G/197G)** | **Critical:** expand to **300Gi+** or take GCE PD snapshot before any `pg_dump`; logical backup failed mid-dump 2026-06-16 |
| Single primary, no read replicas | Monitor slow queries; ensure `92_start_time_idx`, `94_launch_mode_index` exist post-migration |
| Large DB on one node | Schedule **`VACUUM (ANALYZE)`** maintenance window; review jobs clean crons (already daily) |
| Postgres 16 + 5.15 app | Supported; verify JDBC driver in 5.15.1-custom |

**Optional infra:**

- Increase `max_connections` only if pool exhaustion in API/jobs logs (currently not observed in survey).
- Consider **PITR / disk snapshots** in addition to logical `pg_dumpall` (200Gi logical dump is slow).

---

## 4. RabbitMQ

| Current | Recommendation |
|---------|----------------|
| 1 replica, 8Gi PVC | Single point of failure; enable persistence monitoring |
| `rabbitmqpassword` in plain env | Move to sealed secret / external secrets operator |

For ingest spikes: increase memory limit if publish rates cause flow control in RabbitMQ management UI.

---

## 5. UI / UAT

| Component | Current | Recommendation |
|-----------|---------|----------------|
| UI | 2 replicas, 0% CPU in HPA | OK; CDN/cache static assets at ingress if not already |
| UAT | 2 replicas, 15% memory | OK; ensure SAML session env tuned (`RP_SAML_SESSION-LIVE`, `RP_SESSION_LIVE`) |

---

## 6. Index service

Uses custom `service-index-6.0-custom` with `K8S_MODE=true`. When migrating to **5.15.0** official index, validate index pod still resolves UI/API routes via ingress.

---

## 7. Ingress / network

- External: GCE LB + managed cert — OK.
- Internal: nginx — OK for gRPC/internal automation.
- Verify **`reportportal-gateway-ingress`** backend timeout for long widget/API queries (multilevel widget can run 2–3 minutes).

**Proposal:**

```yaml
# nginx internal ingress annotation example
nginx.ingress.kubernetes.io/proxy-read-timeout: "300"
nginx.ingress.kubernetes.io/proxy-send-timeout: "300"
```

Apply to both external (if using nginx) or GCE backend timeout equivalent.

---

## 8. Storage (S3)

- `singleBucket` flag set — good for simplified paths.
- Ensure lifecycle rules on `qa6-reportportal-bucket` for old attachments/logs if jobs clean crons lag.

---

## 9. Observability gaps

- Prometheus enabled on API — add dashboards for: launch ingest rate, DB pool, RabbitMQ queue depth, analyzer latency.
- Alert on `reportportal-api` pod restarts (one pod had 3 restarts in 9d).

---

## 10. Migration-related performance

Running **6.0-custom API** against **5.15.x jobs/analyzer** may cause retry/error paths. Aligning to **5.15.1-custom** (single stack) reduces auth/schema friction and simplifies tuning.

See [`QA6_DB_MIGRATION_5_15_DOWNGRADE.md`](QA6_DB_MIGRATION_5_15_DOWNGRADE.md).

---

## Priority matrix

| Priority | Change | Effort | Impact |
|----------|--------|--------|--------|
| P0 | Full DB backup + GCS | Low | Safety |
| P0 | Migrate to 5.15.1-custom stack | High | Stability + perf |
| P1 | Reduce analyzer/train replicas after metrics review | Medium | **Large** memory savings |
| P1 | Plugin load cron PT10S → PT5M | Low | Medium API/S3 load reduction |
| P2 | Ingress timeout 300s for widget API | Low | UX/timeouts |
| P2 | `history.old=true` on API | Low | History query correctness |
| P3 | RabbitMQ HA / secrets hardening | Medium | Resilience |
