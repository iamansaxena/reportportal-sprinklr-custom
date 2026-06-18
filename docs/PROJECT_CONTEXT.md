# Project context (Sprinklr ReportPortal stable fork)

Quick reference for AI assistants and engineers. **Read this first** when resuming work — environment, widget semantics, count pitfalls, and debugging conclusions are here so you do not need to re-explain them.

---

## 1. Repository purpose

- **Fork:** ReportPortal **26.0.2** stack on **5.15.x** services (not 6.0/develop).
- **Goal:** Stable internal deployment + **Test Stability (flakiness)** multilevel widget per PRD.
- **Workspace:** `reportportal-stable/` (Docker Compose local; Helm for prod).
- **Branch naming:** `sprinklr-custom` on each service repo.

---

## 2. Pinned versions and custom images

| Service | Version | Custom image (local/prod) |
|---------|---------|---------------------------|
| service-api | 5.15.1 | `reportportal/service-api:5.15.1-custom` |
| service-ui | 5.15.2.1 | `reportportal/service-ui:5.15.2.1-custom` |
| service-authorization | 5.15.0 | official |
| service-jobs | 5.15.0 | official |
| service-index | 5.15.0 | official |
| migrations | 5.15.1 | official |
| service-auto-analyzer | 5.15.1 | official |
| JIRA Cloud plugin | 5.13.9-custom | `JIRA Cloud-5.13.9-custom.jar` in API plugin bucket |

**Build/deploy:** `docs/CUSTOM_BUILD_AND_DEPLOY.md`

---

## 3. Local environment

| Item | Value |
|------|-------|
| UI | http://localhost:8080/ui |
| Compose | `docker-compose.reportportal.yml` |
| Env | `.env` (root) |
| Admin | `superadmin` / `RP_INITIAL_ADMIN_PASSWORD` (default `RpLocal2025!`) |
| DB | Postgres in compose: `rpuser` / `rppass` / `reportportal` |

---

## 4. Test Stability widget — reference instance

| Item | ID / value |
|------|------------|
| Dashboard | **1575** — http://localhost:8080/ui/#default_personal/dashboard/1575 |
| Widget | **1582** — “Service - Voice - DND_084”, type `testStabilityFlakiness` |
| Filter | **1251** — “Voice_Outbound_Overall [DND]” (15 voice SUB_MODULEs, ANY match) |
| Grouping | `attributeKeys: [MODULE, SUB_MODULE, SEVERITY]` |
| Launch scope | `latestLaunchesOnly: true` — **counts** from latest launch per name; **transitions** from last N instances per name |
| Counting | `aggregateByTestName: false` — one row per `launch_id × unique_id` (Launches TOTAL parity) |
| History depth | `itemsCount: 10` — last N **pipeline runs** per logical launch name for transitions |
| Leaf types | `includeMethods: false` — STEP/TEST/SCENARIO leaves only |

**Widget API (multilevel):**

```text
GET /api/v1/default_personal/widget/multilevel/1582?attributes=voice,call-retry,smoke
```

---

## 5. Count semantics (filter 1251, MODULE=voice)

Do **not** compare unrelated totals without checking scope and merge settings.

| Metric | Value | Meaning |
|--------|-------|---------|
| Launches page — distinct names | **85** | Latest run per pipeline in filter 1251 |
| Launches page — sum of TOTAL column | **1275** | `statistics$executions$total` across those 85 launches |
| Widget MODULE `voice` (current config) | **1268** | Merge OFF + latest-only; one row per launch×case |
| Widget SUB_MODULE sum (current config) | **1268** | Aligned with module (each launch has one SUB_MODULE) |
| Gap widget vs Launches TOTAL | **7** | Leaf item type / stats nuance (expected ±7) |

### Gap 1 (historical — merge ON, last 10 instances/name)

| Level | Count |
|-------|-------|
| MODULE `voice` | **765** (distinct normalized test **titles**) |
| Sum of SUB_MODULE rows | **801** |
| Difference | **36** tests whose title appears in **two** SUB_MODULEs |

Examples: 35 titles span `callback-settings` + `inqueue-callback`; 1 spans `outbound-campaigns` + `suppression-list`. **Summing SUB_MODULE totals exceeds MODULE when merge ON** — by design, not a bug.

### Merge ON vs OFF

| Setting | Key | Effect on totals |
|---------|-----|------------------|
| Merge **OFF** | `launchId + unique_id` | ≈ sum of launch TOTALs (~1268–1275) |
| Merge **ON** | `tn:` + SHA-256(normalized name) | Fewer rows (~765 unique titles); sub-module sum can exceed module |

Full examples: `docs/test-stability-flakiness-widget.md`

---

## 6. Stability bands — classification rules

Source: `commons-dao/.../TestStabilityFlakinessClassifier.java`, `TestStabilityFlakinessAggregator.java`

There is **no “PASSED” band**. Consistently passing tests are **STABLE**.

### Data used per test

1. **Membership** (which rows appear): launches in filter; when `latestLaunchesOnly`, only the latest `launch.id` per `launch.name`.
2. **History** (transitions): last **N launch instances** per logical launch name (`itemsCount`), regardless of latest-only membership.
3. Per logical launch, keep last N runs; merge into one chronological timeline (oldest → newest).
4. Statuses **PASSED**, **FAILED**, **SKIPPED** all participate in transitions.

### Metrics

| Metric | Formula |
|--------|---------|
| **Transition** | Consecutive pair in timeline where status **changes** (any of PASSED/FAILED/SKIPPED) |
| **Flakiness score** | `transitions / (M − 1)` where M = executions in combined window; 0 if M < 2 |
| **Flakiness %** | `round(score × 100)` |
| **Mixed outcomes** | At least two **different** statuses appear anywhere in the window |

### Band assignment (priority order)

| Band | Rule |
|------|------|
| **FLAKY** | Mixed outcomes **and** flakiness score **≥ 0.4** (40%) |
| **TRANSITIONAL** | Mixed outcomes **and** ≥ 1 transition **and** score **< 0.4** |
| **FAILED** | **Not** mixed **and** **latest** execution status is **FAILED** (always failing) |
| **STABLE** | **Not** mixed **and** latest is PASSED or SKIPPED (no status changes in window) |

### Examples

- 10/10 PASSED → **STABLE** (0 transitions, 0% flakiness).
- 9 PASSED + 1 FAILED at end, 1 transition → **TRANSITIONAL** (mixed, score 1/9 ≈ 11%).
- Alternating PASS/FAIL across many runs → **FLAKY** if score ≥ 40%.
- 10/10 FAILED → **FAILED** (not mixed, latest FAILED).

### UI note

- Leaf table **Stability** filter uses these bands.
- Clicking a group band count (e.g. Transitional **12**) drills in with that filter pre-selected.
- **STABLE** is the label for consistently passing tests (not “PASSED”).

---

## 7. Widget navigation (breadcrumbs)

Configured levels: `MODULE → SUB_MODULE → SEVERITY` (+ optional per-launch breakdown after clicking a multi-launch test).

- Breadcrumb trail: **All** / **MODULE: …** / **SUB_MODULE: …** / **SEVERITY: …**
- Every ancestor level is clickable to jump back (`jumpToDepth`).
- UI: `service-ui/.../testStabilityFlaky/testStabilityFlaky.jsx` — `renderStabilityCrumbs` (one slot per `attributeKey`, not off-by-one).

---

## 8. Key backend / UI files

| Area | Path |
|------|------|
| Raw SQL rows | `commons-dao/.../WidgetContentRepositoryImpl.java` — `testStabilityRawExecutionRows` |
| Classifier | `commons-dao/.../TestStabilityFlakinessClassifier.java` |
| Multilevel loader | `service-api/.../TestStabilityFlakinessMultilevelContentLoader.java` |
| Widget options constants | `service-api/.../ContentLoaderConstants.java` — `LATEST_LAUNCHES_ONLY`, `AGGREGATE_BY_TEST_NAME` |
| Leaf table + crumbs | `service-ui/.../testStabilityFlaky/testStabilityFlaky.jsx` |
| Widget controls | `service-ui/.../testStabilityFlakinessControls.jsx` |
| Loader tests | `service-api/.../TestStabilityFlakinessMultilevelContentLoaderTest.java` |

---

## 9. `history.old=true` (API)

| Item | Value |
|------|-------|
| Property | `rp.environment.variable.history.old=true` in `service-api/.../application.properties` |
| Compose | `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD: "true"` on `api` (underscores for Spring) |
| Effect | Log history uses **`unique_id`**, not **`test_case_hash`** |

**Why:** Agents send different `testCaseId` on failure (`|0|1` vs `|1|1`), changing `test_case_hash` and hiding failed runs in history while the stability widget (unique_id) still sees them.

---

## 10. History bar vs stability widget

| Topic | History bar (logs) | Stability widget |
|-------|-------------------|------------------|
| Identity (after fix) | `unique_id` | `unique_id` |
| Scope | Same launch name or all names (toggle) | Filter 1251 + latest 85 or last N instances |
| Default depth | 12 (`DEFAULT_HISTORY_DEPTH`) | `itemsCount` (10) |

### Parent TEST vs child STEP

- **TEST** parent often PASSED when **STEP** child failed.
- Widget counts **leaf** rows (`has_children=false`, `has_stats=true`). Compare STEP items when validating.

### Example (callback-settings critical)

- Test: “Verify callback calls should be dial in timings…”
- Pipeline: `sev1/service_voice_callback-settings_ui_critical`
- Widget: 5 transitions, 56% flakiness with merge/history scope that includes #65, #68 FAILED
- History before `history.old`: gaps at failed runs due to hash split

---

## 11. Verification snippets

```bash
# Postgres
docker exec -e PGPASSWORD=rppass postgres psql -U rpuser -d reportportal -c "SELECT 1"

# OAuth token
TOKEN=$(curl -s -X POST 'http://localhost:8080/uat/sso/oauth/token' \
  -H 'Authorization: Basic dWk6dWltYW4=' \
  -d 'grant_type=password&username=superadmin&password=RpLocal2025!' \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])")

# Widget MODULE voice total
curl -s "http://localhost:8080/api/v1/default_personal/widget/multilevel/1582" \
  -H "Authorization: Bearer $TOKEN" | python3 -c "
import sys,json
g=json.load(sys.stdin)['content']['result']['groups']
v=next(x for x in g if x['groupLabel']=='voice')
print('MODULE voice:', v['totalTests'])"

# Rebuild API (host Gradle + local JAR image)
cd service-api && JAVA_HOME=$(/usr/libexec/java_home -v 21) ./gradlew bootJar -x test -Dorg.gradle.project.version=5.15.1-custom
cd .. && docker build -f Dockerfile.service-api.local-jar -t reportportal/service-api:5.15.1-custom .
docker compose -f docker-compose.reportportal.yml up -d --force-recreate api

# Rebuild UI
cd service-ui/app && npm run build && cd .. && docker build -f Dockerfile.prebuilt -t reportportal/service-ui:5.15.2.1-custom .
docker compose -f docker-compose.reportportal.yml up -d --force-recreate ui
```

**API JAR pitfall:** `Dockerfile.service-api.local-jar` must copy `service-api-5.15.1-custom-exec.jar` explicitly — wildcard picks stale siblings.

---

## 12. Docs map

| Doc | Use |
|-----|-----|
| `docs/PROJECT_CONTEXT.md` | This file |
| `docs/FEATURES_AND_IMPROVEMENTS.md` | Fork features, improvements, known issues |
| `docs/PRODUCTION_DEPLOYMENT.md` | Helm production runbook |
| `docs/test-stability-flakiness-widget.md` | Widget spec, Gap 1, merge semantics |
| `docs/CUSTOM_BUILD_AND_DEPLOY.md` | Build images, local Compose deploy |
| `docs/WIDGET_PRD.md` | Product requirements |
| `docs/PRODUCTION_SETUP_ISSUES_AND_FIXES.md` | DB restore, storage |

---

## 14. Jira Cloud — Post Issue, logs, ticket tooltip (5.15.2.1-custom)

### Post Issue field contract

| Layer | Value type | Example |
|-------|------------|---------|
| **UI / form state** | `valueName` (display) | `26.7_Bug_L3`, `UI`, `Low` |
| **API payload — options** | `valueName` | Plugin `mapAllowedValue` matches Jira create-meta `value`/`name` |
| **API payload — fixVersions** | `valueId` | `49386` — plugin maps to `{id: "49386"}` |

**Key UI code:** `service-ui/.../dynamicFieldsSection/utils.js` — `mapFieldValuesForApi()`, `findDefinedOption()`, `toDisplayOption()`.

### Debugging 40302

UI shows generic **40302** (`Impossible interact with integration.`). Real Jira errors are in API logs:

```bash
docker logs reportportal-stable-api-1 2>&1 | grep PostTicketCommand | tail -5
```

Common traps:

- **Invalid Linked Issues** default (`issuelinks` URL to deleted/inaccessible issue) — ticket may create then fail on `issueLink` step.
- **Wrong value type** — numeric IDs on option fields (pre-5.15.2.1) instead of display names.

### Post Issue logs (5.15.2.1+)

| Before | After |
|--------|-------|
| Max **50** logs, all levels, **no ORDER BY** | **ERROR + FATAL only**, **no limit**, ordered by `log_time ASC` |
| Nested child-step logs could crowd out errors | `findErrorFatalLogsUnderTestItemByLaunchIdAndTestItemIds` in commons-dao |

Plugin: custom `JIRA Cloud-5.13.9-custom.jar` — `JIRATicketDescriptionService` uses new DAO method when `includeLogs` is true.

**Risk:** Jira description field size (~32k) may truncate very long error trails.

### Ticket hover tooltip

- **Fetch:** `getIssue` plugin command (JIRA Cloud) or `GET /bts/{project}/ticket/{id}`.
- **Cache:** localStorage 15 min per `{btsProject}_{ticketId}`.
- **Fields (5.15.2.1+):** Summary, Status, Reporter, Assignee, Created, Fix version(s), Severity (`customfield_22858` for CARE).
- **UI:** `issueInfoTooltip.jsx`, `adaptiveIssueList/issueInfo.jsx`.

**Local integration:** ID **24** (CARE), Jira `sprinklr.atlassian.net`, plugin `JIRA Cloud-5.13.9-custom.jar`.

---

## 13. Agent instructions

- Staff-level QA + software architect bar (`.cursor/rules/senior-qa-architect.mdc`).
- Validate UI ↔ API ↔ DB; distinct logical test vs item counts; launch ID vs display name.
- Do not commit unless user asks; do not edit attached plan files for implementation-only tasks.
- Rebuild custom images before claiming live verification after Java/UI changes.
