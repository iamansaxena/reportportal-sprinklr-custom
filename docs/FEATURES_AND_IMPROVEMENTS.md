# Sprinklr fork — features and improvements

Catalog of custom changes vs upstream ReportPortal **5.15.x / 26.0.2**. For environment IDs and debugging context see [`PROJECT_CONTEXT.md`](PROJECT_CONTEXT.md). For widget semantics see [`test-stability-flakiness-widget.md`](test-stability-flakiness-widget.md).

---

## Test Stability (flakiness) widget

### Multilevel widget type

| | |
|---|---|
| **What changed** | New widget type `testStabilityFlakiness` with multilevel drill-down (MODULE → SUB_MODULE → SEVERITY → leaf tests). |
| **User-visible effect** | Dashboard widget shows stability bands, flakiness %, transitions, and drill-down breadcrumbs. |
| **Key files** | `service-api/.../TestStabilityFlakinessMultilevelContentLoader.java`, `service-ui/.../testStabilityFlaky/testStabilityFlaky.jsx`, `commons-dao/.../TestStabilityFlakinessClassifier.java` |
| **Verify** | Dashboard **1575**, widget **1582**; API: `GET /api/v1/default_personal/widget/multilevel/1582?attributes=voice` |

### Stability bands

| | |
|---|---|
| **What changed** | Four bands: **STABLE**, **FLAKY**, **TRANSITIONAL**, **FAILED** (no “PASSED” band). |
| **User-visible effect** | Leaf table and group band counts filter by these labels. |
| **Rules** | FLAKY: mixed outcomes + score ≥ 40%. TRANSITIONAL: mixed + ≥1 transition + score < 40%. FAILED: not mixed + latest FAILED. STABLE: not mixed + latest PASSED/SKIPPED. |
| **Verify** | Drill to `voice,callback-settings,critical`; callback test shows **5 transitions**, **56%**, **FLAKY**. |

### `latestLaunchesOnly` (default on)

| | |
|---|---|
| **What changed** | Widget option + two-phase loading: **counts** from latest launch per `launch.name`; **transitions** from last N launch instances per name (`itemsCount`). |
| **User-visible effect** | MODULE totals align with Launches page TOTAL sum (~1275 target) instead of history-scale inflation. |
| **Key files** | `WidgetContentRepositoryImpl.testStabilityRawExecutionRows(..., latestLaunchesOnly)`, `TestStabilityFlakinessMultilevelContentLoader.java`, `testStabilityFlakinessControls.jsx` |
| **Verify** | Widget 1582 DB options: `"latestLaunchesOnly": true`. MODULE `voice` total ≈ **1268–1275** (see known issue below). |

### Merge by test name OFF (default)

| | |
|---|---|
| **What changed** | Default `aggregateByTestName: false` — one row per `launch_id × unique_id`. |
| **User-visible effect** | Totals match sum of Launches **TOTAL** column; merge ON collapses to ~765 distinct titles. |
| **Verify** | Widget options: `"aggregateByTestName": false`. Compare with Launches grid for filter **1251**. |

### Leaf launch visibility

| | |
|---|---|
| **What changed** | Leaf table shows `launchName` and `#launchNumber` per row. |
| **User-visible effect** | Users see which pipeline run each test row belongs to when merge is OFF. |
| **Key files** | `testStabilityFlaky.jsx`, `ClassifiedTest` (launchName, launchNumber fields) |
| **Verify** | Drill to SEVERITY leaf; rows include launch name/number columns. |

### Breadcrumb navigation fix

| | |
|---|---|
| **What changed** | `renderStabilityCrumbs` shows **All** + every configured `attributeKey` level (MODULE, SUB_MODULE, SEVERITY). |
| **User-visible effect** | SEVERITY level no longer dropped from breadcrumb trail. |
| **Key files** | `service-ui/.../testStabilityFlaky/testStabilityFlaky.jsx` |
| **Verify** | UI: drill to SEVERITY; breadcrumb shows all four levels, each clickable. |

---

## Component Health Check — drill-down fixes

### Multilevel breadcrumb / loading sync

| | |
|---|---|
| **What changed** | CHC card + table widgets: atomic `isLoading` with breadcrumb updates; spinner clears only when parent `widget` content updates; breadcrumb back uses `activeAttributes.slice(0, id)`; `syncDrillStateFromQueryParameters` for LazyLoad remounts. |
| **User-visible effect** | Drill-down (including 3rd level) no longer shows previous-level buckets while breadcrumb is ahead; MODULE breadcrumb back works without endless spinner. |
| **Key files** | `service-ui/.../componentHealthCheck/componentHealthCheck.jsx`, `componentHealthCheckTable/componentHealthCheckTable.jsx`, `widget.jsx` (fetch promise after parent setState) |
| **Verify** | Dashboard with CHC widget: drill MODULE → SUB_MODULE → third level; buckets match breadcrumb. Breadcrumb back to MODULE reloads top level. |
| **Deploy** | UI only — `iamansaxena/reportportal-custom-sprinklr:service-ui-5.15.2-custom` (same tag, new digest); `kubectl rollout restart deploy/reportportal-ui -n spr-ops` |

---

## Backend — stability data pipeline

### Two-phase classifier (`classifyWithMembershipScope`)

| | |
|---|---|
| **What changed** | History rows feed transition math; membership rows define which tests appear in output. |
| **User-visible effect** | Transitions reflect last N pipeline runs while row counts use latest-only membership. |
| **Key files** | `TestStabilityFlakinessClassifier.classifyWithMembershipScope`, `TestStabilityFlakinessMultilevelContentLoader.classifyScoped` |
| **Verify** | Callback test: **5 transitions** with latest-only counts enabled. |

### Raw execution SQL scope

| | |
|---|---|
| **What changed** | `testStabilityRawExecutionRows` accepts `latestLaunchesOnly`; uses `QueryUtils.createQueryBuilderWithLatestLaunchesOption` when true. |
| **User-visible effect** | Latest-only path restricts to one `launch.id` per `launch.name`. |
| **Key files** | `commons-dao/.../WidgetContentRepositoryImpl.java`, `QueryUtils.java` |
| **Verify** | SQL reference: latest-only all modules ≈ **1275** rows; history last-10 ≈ **10309** (filter 1251). |

---

## History / logs

### `history.old=true`

| | |
|---|---|
| **What changed** | API property `rp.environment.variable.history.old=true` (baked in custom image; overridable via `RP_ENVIRONMENT_VARIABLE_HISTORY_OLD`). |
| **User-visible effect** | Log-page history timeline groups by **`unique_id`** instead of **`test_case_hash`**. Failed runs stay visible when agents change `testCaseId` on failure. |
| **Key files** | `service-api/src/main/resources/application.properties`, `docker-compose.reportportal.yml` |
| **Verify** | History API for known STEP item shows contiguous launch numbers including FAILED #65, #68. See [`CUSTOM_BUILD_AND_DEPLOY.md`](CUSTOM_BUILD_AND_DEPLOY.md) §6. |

**Trade-off:** History may merge runs the agent separated via `testCaseId`; launch renames break `unique_id` chains.

---

## Jira Cloud integration (5.15.2.1-custom)

### Post Issue — display names in UI, correct API payload

| | |
|---|---|
| **What changed** | UI stores `valueName` for dropdowns; `mapFieldValuesForApi()` sends names for option/array/option-with-child fields and **IDs only** for `fixVersions`. |
| **User-visible effect** | Post Issue form shows human-readable labels; Jira ticket creation succeeds for CARE custom fields. |
| **Key files** | `service-ui/.../dynamicFieldsSection/utils.js`, `postIssueModal/postIssueModal.jsx`, `dropdownField.jsx`, `arrayField.jsx` |
| **Verify** | Post Issue on failed STEP; network payload has `"UI"` not `"32269"` for Issue Category; `fixVersions` has `"49386"`. |

### Post Issue — ERROR/FATAL logs only (unlimited)

| | |
|---|---|
| **What changed** | New DAO query `findErrorFatalLogsUnderTestItemByLaunchIdAndTestItemIds`; custom JIRA Cloud plugin uses it instead of capped all-level query. |
| **User-visible effect** | Jira description includes all error/fatal log lines from item + nested steps (not capped at 50 mixed-level logs). |
| **Key files** | `commons-dao/.../LogRepositoryCustomImpl.java`, `plugin-bts-jira-cloud/.../JIRATicketDescriptionService.java` |
| **Verify** | Post with Include logs; Jira issue description panel lists ERROR/FATAL lines only. |

### Ticket hover tooltip — extended metadata

| | |
|---|---|
| **What changed** | `GetIssueCommand` requests reporter, assignee, created, fixVersions, severity; `Ticket` DTO extended; tooltip renders new fields. |
| **User-visible effect** | Hover on `CARE-xxxxx` link shows Reporter, Assigned Developer(s), Created, Status, Fix version, Severity. |
| **Key files** | `plugin-bts-jira-cloud/.../GetIssueCommand.java`, `JIRATicketUtils.java`, `issueInfoTooltip.jsx`, `issueInfo.jsx` |
| **Verify** | Hover linked ticket on step grid; tooltip shows fields beyond Summary/Status. |

### Known traps

- **40302** masks real Jira error — check API logs (`PostTicketCommand`).
- **Linked Issues** default pointing to invalid issue (e.g. `CARE-107518`) fails after create on `issueLink` step.

---

## UI fixes

### Auth installed-plugins null guard

| | |
|---|---|
| **What changed** | `pageData.details?.name \|\| pageData.name` in installed plugins tab handler. |
| **User-visible effect** | LDAP/AD/SAML plugin pages open without console error when `details` is absent. |
| **Key files** | `service-ui/.../installedTab/installedTab.jsx` |
| **Verify** | Project Settings → Plugins → Installed → click LDAP/AD. |

### Filter attribute pair editing

| | |
|---|---|
| **What changed** | Filter attribute key-value pairs are editable in-place (click to edit) instead of remove-and-re-add only. |
| **User-visible effect** | Launch/Step/Suite filter creation: fix typos in attribute pairs without deleting and re-adding. |
| **Key files** | `service-ui/.../inputConditionalAttributes/inputConditionalAttributes.jsx` |
| **Verify** | Create filter → add attribute pair → click pair → edit key/value → save filter → reopen. |

---

## Ops / production compatibility

Documented in [`PRODUCTION_SETUP_ISSUES_AND_FIXES.md`](PRODUCTION_SETUP_ISSUES_AND_FIXES.md):

| Issue | Fix summary |
|-------|-------------|
| `schema_migrations` version out of range | Align to migrations image max (e.g. 112) |
| Missing `onboarding` table | Run `docs/sql/ensure_onboarding_table_5_15.sql` |
| Missing `prj-plugins` bucket | Create filesystem/S3 bucket directory |
| UAT `project.creation_date` missing | Run `docs/sql/fix_project_columns_for_5_15_uat.sql` |
| Extension plugin binaries missing | Disable in DB or copy JARs to storage |

---

## Known issues / in progress

### Count regression (MODULE voice total)

| | |
|---|---|
| **Status** | **Open** — under investigation |
| **Symptom** | MODULE `voice` total shows **5453** instead of expected **~1268–1275** after two-phase loader deploy. |
| **Expected** | SUB_MODULE sum equals MODULE total (~1275) with `latestLaunchesOnly: true`, merge OFF. |
| **Working** | Transition math (callback: 5 transitions, 56%, FLAKY) is correct. |
| **Likely cause** | Membership scope not narrowing counts at runtime despite DB option `latestLaunchesOnly: true`. |

---

## Custom images summary

| Image | Tag | When to rebuild |
|-------|-----|-----------------|
| `reportportal/service-api` | `5.15.1-custom` | `service-api/**`, `commons-dao/**` |
| `reportportal/service-ui` | `5.15.2.1-custom` | `service-ui/**` |
| JIRA Cloud plugin JAR | `JIRA Cloud-5.13.9-custom` | `plugin-bts-jira-cloud/**` |

Build instructions: [`CUSTOM_BUILD_AND_DEPLOY.md`](CUSTOM_BUILD_AND_DEPLOY.md). Production Helm deploy: [`PRODUCTION_DEPLOYMENT.md`](PRODUCTION_DEPLOYMENT.md).
