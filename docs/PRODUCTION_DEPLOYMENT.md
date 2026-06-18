# Production deployment (Helm)

Step-by-step guide for deploying the **Sprinklr custom fork** to Kubernetes using Helm. For local Docker Compose development, see [`CUSTOM_BUILD_AND_DEPLOY.md`](CUSTOM_BUILD_AND_DEPLOY.md) §5.

**QA6 production:** `https://reportportal.sprinklr.com` · namespace `spr-ops` · registry `iamansaxena/reportportal-custom-sprinklr`

**Feature catalog:** [`FEATURES_AND_IMPROVEMENTS.md`](FEATURES_AND_IMPROVEMENTS.md)

---

## 1. Image registry (QA6)

All custom application images and **mirrored dependency images** live on Docker Hub:

| Component | Image |
|-----------|--------|
| API | `iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom` |
| UI | `iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2.1-custom` |
| Postgres (mirrored) | `iamansaxena/reportportal-custom-sprinklr:bitnamilegacy-postgresql-16.6.0-debian-12-r2` |
| Postgres exporter (mirrored) | `iamansaxena/reportportal-custom-sprinklr:bitnamilegacy-postgres-exporter-0.15.0-debian-12-r43` |
| UAT / Index / Jobs / Migrations | Official `reportportal/*` tags (see [`docs/helm/qa6-values.yaml`](helm/qa6-values.yaml)) |

**Build for GKE:** always **`linux/amd64`** (`docker buildx build --platform linux/amd64 ... --push`).

**UI `5.15.2.1-custom` includes:** Jira Post Issue display-name fix, richer ticket hover tooltip (Reporter, Assignee, Created, Fix version, Severity), ERROR/FATAL-only unlimited logs on tickets (requires custom `JIRA Cloud-5.13.9-custom.jar` + API rebuild).

**UI `5.15.2-custom` (prior):** Component Health Check drill-down loading fix (card + table widgets).

---

## 2. Build and push custom images

### API

```bash
cd service-api
JAVA_HOME=$(/usr/libexec/java_home -v 21) ./gradlew bootJar -x test -Dorg.gradle.project.version=5.15.1-custom
cd ..
docker buildx build --platform linux/amd64 -f Dockerfile.service-api.local-jar \
  -t iamansaxena/reportportal-custom-sprinklr:service-api-5.15.1-custom --push .
```

### UI

```bash
./scripts/push-ui-prod-image.sh
# or manually: npm run build in service-ui/app, then buildx push Dockerfile.prebuilt
```

### Postgres (mirror — required on GKE QA6)

GKE nodes pull `docker.io` via `mirror.gcr.io`. **`bitnamilegacy/postgresql`** and **`postgres-exporter`** often fail with **403 Forbidden**. Mirror once, then reference mirrored tags in Helm:

```bash
./scripts/push-postgres-prod-images.sh
```

---

## 3. Helm values (spr-helm-charts)

**GitLab MR:** [!2588](https://prod-gitlab.sprinklr.com/itops/spr-helm-charts/-/merge_requests/2588) — branch `SRE-869-qa6-rp-515-custom` → `SRE-869`

| File | Purpose |
|------|---------|
| `charts/reportportal/env/qa6-values.yaml` | QA6 overlay (images, S3 storage, analyzers 10+15, Postgres mirror, 300Gi PVC) |
| `docs/helm/qa6-values.yaml` | Doc copy (keep in sync with MR) |
| `docs/helm/sprinklr-values.yaml` | Shorter reference for non-QA6 / local Helm experiments |

**ArgoCD app:** `qa6-selenium-gke-reportportal` · `targetRevision: SRE-869`  
Ensure `helm.valueFiles` includes **`env/qa6-values.yaml`** after MR merge, then sync when ready.

Key overrides:

| Setting | Purpose |
|---------|---------|
| `serviceapi.image` | Custom API + `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD=true` |
| `serviceui.image` + `pullPolicy: Always` | Custom UI; same tag gets new digest on UI-only fixes |
| `storage.type: s3` | Maps to `DATASTORE_TYPE=s3` (not `aws-s3`) |
| `postgresql.image` / `postgresql.metrics.image` | Mirrored Bitnami images (avoid mirror.gcr.io 403) |
| `serviceanalyzer.replicaCount` / `serviceanalyzertrain.replicaCount` | 10 + 15 on QA6 |

---

## 4. Deploy / upgrade workflows

### Full Helm upgrade (after MR merge + ArgoCD sync)

```bash
helm upgrade --install reportportal ./charts/reportportal \
  --namespace spr-ops \
  -f values.yaml \
  -f env/qa6-values.yaml \
  --wait --timeout 15m
```

### JIRA Cloud plugin (custom)

```bash
./scripts/build-jira-cloud-plugin-custom.sh
# Upload JIRA Cloud-5.13.9-custom.jar to API plugin bucket; re-upload in Administration → Plugins if needed.
```

Rebuild API when `commons-dao` or `commons` `Ticket` changed (plugin shadows `commons-dao` into the JAR; API serves plugin commands).

### UI-only rollout (5.15.2.1-custom)

When only `service-ui` changed and tag is `service-ui-5.15.2.1-custom`:

```bash
# 1. Push new amd64 image (scripts/push-ui-prod-image.sh)
# 2. On k8s master:
kubectl set image deploy/reportportal-ui -n spr-ops \
  ui=iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2.1-custom
kubectl rollout restart deploy/reportportal-ui -n spr-ops
kubectl rollout status deploy/reportportal-ui -n spr-ops --timeout=5m
```

Or: `./scripts/prod-rollout-ui-chc-fix.sh` from a machine with `kubectl` access.

### UI-only rollout (legacy tag `5.15.2-custom`)

When only `service-ui` changed and tag stays `service-ui-5.15.2-custom`:

```bash
# 1. Push new amd64 image (scripts/push-ui-prod-image.sh)
# 2. On k8s master:
kubectl set image deploy/reportportal-ui -n spr-ops \
  ui=iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom
kubectl rollout restart deploy/reportportal-ui -n spr-ops
kubectl rollout status deploy/reportportal-ui -n spr-ops --timeout=5m
```

Or: `./scripts/prod-rollout-ui-chc-fix.sh` from a machine with `kubectl` access.

### Postgres emergency (ImagePullBackOff on bitnamilegacy)

If `reportportal-postgresql-0` shows `403` from `mirror.gcr.io` for `bitnamilegacy/*`:

```bash
# After push-postgres-prod-images.sh
kubectl set image statefulset/reportportal-postgresql -n spr-ops \
  postgresql=iamansaxena/reportportal-custom-sprinklr:bitnamilegacy-postgresql-16.6.0-debian-12-r2 \
  metrics=iamansaxena/reportportal-custom-sprinklr:bitnamilegacy-postgres-exporter-0.15.0-debian-12-r43
kubectl delete pod reportportal-postgresql-0 -n spr-ops
kubectl rollout restart deploy/reportportal-api deploy/reportportal-uat deploy/reportportal-jobs -n spr-ops
```

PVC `data-reportportal-postgresql-0` is unchanged — data is safe.

---

## 5. Pre-flight (restored production database)

If deploying against a **restored prod DB**, run through [`PRODUCTION_SETUP_ISSUES_AND_FIXES.md`](PRODUCTION_SETUP_ISSUES_AND_FIXES.md):

| Check | Action |
|-------|--------|
| `schema_migrations` version | Align to migrations image max (e.g. **113** for QA6 cutover) |
| `onboarding` table | `docs/sql/ensure_onboarding_table_5_15.sql` |
| `owned_entity.locked` | Official migration **112** |
| Storage bucket | `qa6-reportportal-bucket` (S3) |
| `DATASTORE_TYPE` | **`s3`** on API/UAT |

---

## 6. Post-deploy verification

### 6.1 Pod health

```bash
kubectl get pods -n spr-ops | grep reportportal
```

Expected: `postgresql` **2/2**, `api` **2/2** (or 1/2 + audit sidecar), `ui` **2/2**, `uat` **2/2**.

```bash
curl -s https://reportportal.sprinklr.com/ui/health    # {"status":"UP"}
curl -s https://reportportal.sprinklr.com/api/health
curl -s https://reportportal.sprinklr.com/uat/health
```

API startup takes **~60–70 seconds** after Postgres is ready.

### 6.2 UI build verification

Hard refresh the browser. New UI bundles use hash `main.app.74535197.js` (CHC fix build; hash changes per webpack build).

### 6.3 Component Health Check (UI)

On a dashboard with CHC widget:

1. Drill MODULE → SUB_MODULE → third level — buckets match breadcrumb (no previous-level flash).
2. Breadcrumb back to MODULE — loads top level without endless spinner.

### 6.4 Test Stability widget (API smoke)

See §6.4 in prior docs / [`PROJECT_CONTEXT.md`](PROJECT_CONTEXT.md) — widget **1582**, dashboard **1575**.

### 6.5 Jira Cloud (5.15.2.1-custom)

Prerequisites: custom `JIRA Cloud-5.13.9-custom.jar` uploaded; API rebuilt if `commons-dao` changed; CARE integration active.

| Check | Expected |
|-------|----------|
| Post Issue — dropdown labels | Display names (`26.7_Bug_L3`, `UI`, …), not raw IDs |
| Post Issue — payload | Option **names** in `fields[].value`; `fixVersions` as numeric IDs |
| Post Issue — Include logs | Jira description has **all ERROR/FATAL** lines (chronological), not capped at 50 |
| Ticket hover (`CARE-xxxxx`) | Tooltip: Summary, Reporter, Assignee, Created, Status, Fix version, Severity |
| Invalid `issuelinks` default | Generic **40302** — fix integration default or omit `issuelinks` |

---

## 7. Rollback

1. Re-deploy previous image digests via Helm values or `kubectl set image`.
2. UI: revert to prior `service-ui-5.15.2.1-custom` or `service-ui-5.15.2-custom` digest (or previous tag if tagged).
3. API history: set `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD=false` under `serviceapi.extraEnvs` and roll API.
4. Confirm Postgres **2/2** and OAuth login before notifying users.

---

## 8. Related docs

| Doc | Use |
|-----|-----|
| [`QA6_SESSION_HANDOFF.md`](QA6_SESSION_HANDOFF.md) | Live prod state, access path, open items |
| [`CUSTOM_BUILD_AND_DEPLOY.md`](CUSTOM_BUILD_AND_DEPLOY.md) | Local Compose, rebuild matrix |
| [`FEATURES_AND_IMPROVEMENTS.md`](FEATURES_AND_IMPROVEMENTS.md) | Fork feature catalog |
| [`helm/qa6-values.yaml`](helm/qa6-values.yaml) | QA6 Helm overlay reference |
