# Custom build and deployment (Sprinklr ReportPortal 26.0.2)

Step-by-step guide for building **custom Docker images** from this repo and running them locally or in production. Official upstream images are the baseline; custom images add the **Test Stability (flakiness)** widget and Sprinklr-specific fixes.

---

## 1. What is customized

| Component | Upstream tag | Custom image tag | Main changes |
|-----------|--------------|------------------|--------------|
| `service-api` | 5.15.1 | `reportportal/service-api:5.15.1-custom` | Test stability widget backend, multilevel loader fixes, **`history.old=true`** |
| `service-ui` | 5.15.2 | `reportportal/service-ui:5.15.2.1-custom` | Jira Post Issue, ticket tooltip, Test stability widget UI |
| Other services | 5.15.x | Official images (no custom tag required) | `uat`, `jobs`, `index`, `migrations`, `analyzer` |

### `history.old=true` (API)

**Property:** `rp.environment.variable.history.old=true` in `service-api/src/main/resources/application.properties`

**Effect:** Log-page **history timeline** groups executions by **`unique_id`** instead of **`test_case_hash`**. Failed runs remain visible even when the test agent sends a different `testCaseId` on failure (e.g. `|0|1` vs `|1|1` suffixes).

**Why:** Aligns manual history review with the **Test Stability (flakiness)** widget, which already classifies by `unique_id`.

**Compose override (optional):** `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD: "true"` on the `api` service in `docker-compose.reportportal.yml` — allows changing at deploy time without rebuilding; default should match the image. Use underscores (not hyphens) so Spring binds the property correctly.

**Risks (brief):** History may merge runs the agent separated via `testCaseId`; launch renames break `unique_id` chains. See `docs/PROJECT_CONTEXT.md` for full context.

---

## 2. Prerequisites

- Docker Desktop (or Docker Engine) with Compose v2
- **JDK 21** (for host Gradle builds / faster API iteration)
- **Node 18+** (for UI builds)
- Git submodules initialized for API:

```bash
cd service-api && git submodule update --init --recursive
```

- Copy `.env` from repo root (or `.env.example` if present). Key variables:

```bash
API_IMAGE=reportportal/service-api:5.15.1-custom
UI_IMAGE=reportportal/service-ui:5.15.2.1-custom
RP_INITIAL_ADMIN_PASSWORD=RpLocal2025!   # must match DB bcrypt for superadmin
```

---

## 3. Build custom API image

### Option A — Full Docker build (recommended for CI / clean room)

Builds `service-api` + `commons-dao` inside Docker:

```bash
cd /path/to/reportportal-stable

export API_APP_VERSION=5.15.1-custom

docker compose -f docker-compose.reportportal.yml build api

docker tag reportportal/service-api:5.15.1-custom reportportal/service-api:5.15.1-custom
# (compose build already tags per API_IMAGE / build args)
```

**Dockerfile:** `Dockerfile.service-api` (repo root context).

### Option B — Host Gradle + slim runtime image (faster local iteration)

```bash
cd service-api
JAVA_HOME=$(/usr/libexec/java_home -v 21) ./gradlew bootJar -x test -Dorg.gradle.project.version=5.15.1-custom

cd ..
# Uses explicit JAR name — remove stale *-exec.jar siblings or this Dockerfile copies the wrong file
docker build -f Dockerfile.service-api.local-jar -t reportportal/service-api:5.15.1-custom .
```

**Verify JAR contains changes:**

```bash
unzip -p service-api/build/libs/service-api-*exec.jar BOOT-INF/classes/application.properties | grep history.old
# expect: rp.environment.variable.history.old=true
```

---

## 4. Build custom UI image

```bash
cd service-ui/app
npm ci --legacy-peer-deps
npm run build

cd ..
docker build -f Dockerfile.prebuilt -t reportportal/service-ui:5.15.2.1-custom .
```

Or via compose:

```bash
docker compose -f docker-compose.reportportal.yml build ui
```

---

## 5. Run locally

```bash
# Infra + core (no analyzer)
docker compose -f docker-compose.reportportal.yml --profile core up -d

# Full stack
docker compose -f docker-compose.reportportal.yml up -d

# Recreate API/UI after new images
docker compose -f docker-compose.reportportal.yml up -d --force-recreate api ui
```

| URL | Purpose |
|-----|---------|
| http://localhost:8080/ui | UI |
| http://localhost:8080/api | API (via Traefik strip prefix) |
| http://localhost:8081 | Traefik dashboard |

**Login:** `superadmin` / value of `RP_INITIAL_ADMIN_PASSWORD` in `.env`.

**DB restore / migration issues:** see `docs/PRODUCTION_SETUP_ISSUES_AND_FIXES.md`.

---

## 6. Verify `history.old=true` after deploy

### 6.1 API health

```bash
docker compose -f docker-compose.reportportal.yml ps api
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080/api/health
```

### 6.2 History API — failed launches visible

Replace `TOKEN` and use a known STEP `item_id` (example: launch #73 callback-settings critical test):

```bash
TOKEN=$(curl -s -X POST 'http://localhost:8080/uat/sso/oauth/token' \
  -H 'Authorization: Basic dWk6dWlzZWNyZXQ=' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -d 'grant_type=password&username=superadmin&password=RpLocal2025!' \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])")

curl -s "http://localhost:8080/api/v1/default_personal/item/history?historyDepth=15&type=line&filter.eq.id=20917902" \
  -H "Authorization: Bearer $TOKEN" \
  | python3 -c "
import json,sys
d=json.load(sys.stdin)
for el in d.get('content',[]):
  for it in el.get('resources',[]):
    print(it.get('launchNumber'), it.get('status'))
"
```

**Expected (with `history.old=true`):** launch numbers **#65** and **#68** appear as **FAILED** in the sequence (no gaps between #64 and #66).

**Before change (`history.old=false`):** #63, #65, #68 missing from timeline (hash split).

### 6.3 UI smoke

1. Open launch #73 test logs (STEP item for callback-settings critical case).
2. History bar should show **contiguous** launch numbers including red **#65** / **#68** segments.
3. Compare with Test Stability widget transitions on dashboard `1575` / widget `1582`.

### 6.4 Test Stability widget smoke (post-deploy)

Replace `TOKEN` and use widget **1582** / filter **1251** if present in your DB:

```bash
# MODULE voice total (target ~1268–1275 with latestLaunchesOnly + merge OFF)
curl -s "http://localhost:8080/api/v1/default_personal/widget/multilevel/1582" \
  -H "Authorization: Bearer $TOKEN" | python3 -c "
import sys,json
g=json.load(sys.stdin)['content']['result']['groups']
v=next(x for x in g if x['groupLabel']=='voice')
print('MODULE voice:', v['totalTests'])"

# Callback drill — transitions should be 5, flakiness 56%
curl -s "http://localhost:8080/api/v1/default_personal/widget/multilevel/1582?attributes=voice,callback-settings,critical" \
  -H "Authorization: Bearer $TOKEN" | python3 -c "
import sys,json
rows=json.load(sys.stdin)['content']['result']['testStabilityFlakiness']
for r in rows:
  if 'Verify callback calls should be dial' in r.get('name',''):
    print('callback:', r['transitions'], 'transitions', r['flakinessPercent'], '%')"
```

**Known open issue:** count regression may show **5453** instead of ~1275 until membership-scope fix lands; transition math (5 / 56%) should still pass. See [`FEATURES_AND_IMPROVEMENTS.md`](FEATURES_AND_IMPROVEMENTS.md).

---

## 7. Production deployment checklist

**For full Helm production steps see [`docs/PRODUCTION_DEPLOYMENT.md`](PRODUCTION_DEPLOYMENT.md).**

**QA6 Helm overlay:** [`docs/helm/qa6-values.yaml`](helm/qa6-values.yaml) (sync with spr-helm-charts MR [!2588](https://prod-gitlab.sprinklr.com/itops/spr-helm-charts/-/merge_requests/2588)).

1. **Build and push** custom images (amd64):

   ```bash
   ./scripts/push-ui-prod-image.sh          # service-ui-5.15.2.1-custom
   ./scripts/build-jira-cloud-plugin-custom.sh  # JIRA Cloud-5.13.9-custom.jar
   ./scripts/push-postgres-prod-images.sh   # mirrored bitnamilegacy postgres + exporter (GKE)
   # API: see PRODUCTION_DEPLOYMENT.md §2
   ```

2. **Helm / ArgoCD:** merge MR !2588 → sync `qa6-selenium-gke-reportportal` with `env/qa6-values.yaml`.

3. **UI-only hotfix:** same tag + `pullPolicy: Always` + `./scripts/prod-rollout-ui-chc-fix.sh`.

4. **Confirm** `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD=true` on API pods and `DATASTORE_TYPE=s3`.

5. **Post-deploy:** `/ui/health`, `/api/health`, `/uat/health` + CHC 3-level drill smoke (see PRODUCTION_DEPLOYMENT.md §6).

**API warm-up:** After API rollout, wait **~60–70 seconds** before login smoke tests. Postgres must be **2/2** first.

---

## 8. Rebuild matrix (when to rebuild what)

| Change location | Rebuild | Recreate container |
|-----------------|---------|-------------------|
| `service-api/**` or `commons-dao/**` | `api` | `api` |
| Two-phase stability loader (`commons-dao` classifier + `service-api` loader) | **both modules → `api`** | `api` |
| `service-ui/**` | `ui` | `ui` |
| `docker-compose.reportportal.yml` env only | — | `api` (if env changed) |
| `application.properties` only | `api` | `api` |

---

## 9. Related docs

- `docs/PROJECT_CONTEXT.md` — session context, widget behavior, known data quirks
- `docs/FEATURES_AND_IMPROVEMENTS.md` — fork feature catalog and known issues
- `docs/PRODUCTION_DEPLOYMENT.md` — Helm production runbook
- `docs/test-stability-flakiness-widget.md` — widget design and API
- `docs/PRODUCTION_SETUP_ISSUES_AND_FIXES.md` — DB restore and storage pitfalls
- `README.md` — repo overview and pinned versions
