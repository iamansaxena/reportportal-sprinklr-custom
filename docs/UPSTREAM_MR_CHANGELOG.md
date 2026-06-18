# Upstream contribution — Sprinklr ReportPortal customizations (5.15.x)

Cross-repository change set contributed from production fork maintained by **iamansaxena**.  
Each linked PR targets the **official** `reportportal/*` repository on branch **`develop`** (or **`master`** for kubernetes), rebased as a single commit where possible.

**Full custom backup (including Sprinklr-only code):** https://github.com/iamansaxena/reportportal-sprinklr-custom — see `README-SPRINKLR-FORK.md` and `sprinklr-custom` branch on each service fork.

## Sprinklr-only (not in upstream MRs)

These remain on fork branch **`sprinklr-custom`** only:

- Jira **fixVersions** — tooltip field, `Ticket` DTO, plugin fetch/map, Post Issue version-ID payload (`utils.js`)

## Related pull requests

| Repository | Upstream PR | Custom branch |
|------------|-------------|---------------|
| commons | https://github.com/reportportal/commons/pull/87 | `iamansaxena:sprinklr-custom-upstream` |
| commons-dao | https://github.com/reportportal/commons-dao/pull/1219 | `iamansaxena:sprinklr-custom-upstream` |
| service-api | https://github.com/reportportal/service-api/pull/2721 | `iamansaxena:sprinklr-custom-upstream` |
| service-ui | https://github.com/reportportal/service-ui/pull/5461 | `iamansaxena:sprinklr-custom-upstream` |
| plugin-bts-jira-cloud | https://github.com/reportportal/plugin-bts-jira-cloud/pull/127 | `iamansaxena:sprinklr-custom-upstream` |
| migrations | https://github.com/reportportal/migrations/pull/443 | `iamansaxena:sprinklr-custom-upstream` |
| kubernetes | https://github.com/reportportal/kubernetes/pull/543 | `iamansaxena:sprinklr-custom-upstream` |

## 1. Test Stability / Flakiness widget (multilevel)

**Repos:** `commons-dao`, `service-api`, `service-ui`, `migrations`

### User-visible behavior
- New widget type `testStabilityFlakiness` with drill-down: MODULE → SUB_MODULE → SEVERITY → leaf tests.
- Stability bands: **STABLE**, **FLAKY**, **TRANSITIONAL**, **FAILED**.
- Options: `latestLaunchesOnly` (default on), `aggregateByTestName` (default off).
- Leaf rows show launch name and launch number.

### Backend (`commons-dao`, `service-api`)
- `TestStabilityFlakinessClassifier` / `Aggregator` — two-phase loading (membership vs history for transitions).
- `WidgetContentRepositoryImpl.testStabilityRawExecutionRows` — latest-launch-per-name SQL scope.
- `TestStabilityFlakinessMultilevelContentLoader` + validator + optional stream controller.
- `WidgetType.testStabilityFlakiness` registration.

### UI (`service-ui`)
- `testStabilityFlaky.jsx` table widget + `testStabilityFlakinessControls.jsx`.
- Breadcrumb fix for multilevel attribute keys.
- Component Health Check drill-down loading/breadcrumb sync fixes.

### Database (`migrations`)
- `113_test_stability_flakiness_widget.up.sql` / `.down.sql` — widget type enum entry.

---

## 2. Jira Cloud integration

**Repos:** `commons`, `commons-dao`, `plugin-bts-jira-cloud`, `service-ui`

### Post Issue — display names vs API payload (`service-ui`)
- UI stores human-readable `valueName` for dropdowns.
- `mapFieldValuesForApi()` sends **names** for option/array fields (display names in UI, names in API payload).

### Post Issue — ERROR/FATAL logs only, no cap (`commons-dao`, `plugin-bts-jira-cloud`)
- New DAO method: `findErrorFatalLogsUnderTestItemByLaunchIdAndTestItemIds` (ORDER BY `log_time ASC`, no limit).
- Plugin `JIRATicketDescriptionService` uses this when `includeLogs=true`.

### Ticket hover tooltip — extended metadata
- **`commons`:** `Ticket` DTO fields: `reporter`, `assignee`, `created`, `severity`.
- **`plugin-bts-jira-cloud`:** `GetIssueCommand` requests extra Jira fields; `JIRATicketUtils.toTicket()` maps them.
- **`service-ui`:** `issueInfoTooltip.jsx`, `issueInfo.jsx`, i18n, cache key `_tickets_v2`.

---

## 3. Other UI / API fixes

| Area | Repo | Change |
|------|------|--------|
| History grouping | service-api | `rp.environment.variable.history.old=true` (group by `unique_id`) |
| Auth plugins page | service-ui | Null-safe `pageData.details?.name` |
| Filter attributes | service-ui | In-place edit of attribute key/value pairs |
| Helm API deploy | kubernetes | Minor `service-api` deployment template tweak |

---

## Build order (custom 5.15.x line)

1. `commons` → publish / includeBuild  
2. `commons-dao` → publish / includeBuild  
3. `service-api` (depends on dao)  
4. `plugin-bts-jira-cloud` (depends on commons + dao)  
5. `service-ui`  
6. Run `migrations` image through 113  

---

## Verification checklist

- [ ] Dashboard widget: multilevel drill-down, bands, launch columns.
- [ ] Post Issue: CARE custom fields; payload uses names not raw option IDs.
- [ ] Post Issue with logs: only ERROR/FATAL lines in Jira description.
- [ ] Hover linked ticket: Reporter, Assignee, Created, Severity (no fixVersions — Sprinklr-only on fork).
- [ ] History page: failed runs visible when agent changes `testCaseId`.

---

## Notes for upstream reviewers

- Sprinklr-specific Jira field `customfield_22858` (severity) is hard-coded; consider making configurable via integration params.
- `history.old=true` trades off `test_case_hash` grouping — document for operators.
- Widget count scope (`latestLaunchesOnly`) is under active tuning; see known MODULE total regression in internal docs.
