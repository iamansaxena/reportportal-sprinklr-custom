# `attributeTestStability` — implementation design (5.15.x / RP 26.0.2)

Complements [WIDGET_PRD.md](WIDGET_PRD.md) with concrete 5.15.x code touchpoints, API shape, and query strategy. Replaces the 6.0-only `attributeTopTestCases` and `attributeFlakyTests` pair with a single widget.

## 1. Data model (what we classify)

- **Input**: one **launch filter** (same as any other widget) + `widgetOptions.attributeKeys` for multi-level drill (same idea as `ComponentHealthCheckContentLoader` in `service-api` — see `../service-api/.../ComponentHealthCheckContentLoader.java`).
- **Launch window**: for each **launch name** (or equivalent grouping—see §6) in the project, take the **last 10** `launch` rows ordered by time/number, restricted to launches that match the filter. This matches PRD §5.2: *“each matching launch contributes its last 10 executions”*.
- **Test window**: for each `unique_id` that appears in those launches, take that test’s **one outcome per launch execution** in **chronological order** (SKIPPED is a first-class state in the chain per PRD §2.2).
- **Per test (leaf)**:
  - `transitions` = count of sign changes in the status sequence (PASS↔FAIL and involving SKIP as in PRD).
  - `N_actual` = number of execution points in the window (≤ 10 if fewer runs exist); denominator `max(N_actual - 1, 1)` for score when `N_actual > 1`, else 0 transitions.
  - `flakinessScore = transitions / (N_actual - 1)` when `N_actual ≥ 2`.
  - Classification (PRD §1, §3): **Passed** | **Failed** | **Flaky** (score ≥ 0.4) | **Transitional** (mixed, score < 0.4). Pure all-PASS or all-FAIL with no mix → Passed / Failed.
- **Aggregate levels**: for each `attributeKey` at drill depth, group tests by that key’s value (given parent key/value filters) and show **counts** of tests in each bucket plus **sum of transitions** (“switch” column) and an aggregate **flakiness %** (define as weighted or simple average—lock in with product; see PRD open questions in `WIDGET_PRD.md` §7).

## 2. Backend — files and patterns (service-api)

| Area | Action |
| --- | --- |
| Widget type | Add `attributeTestStability` to the `WidgetType` enum in **commons-dao** (dependency JAR) — if upstream enum is not extensible, register the string in `WidgetRQ` / `WidgetPreviewRQ` allowlists and `WidgetConfig` / `WidgetValidatorConfig` the same way `componentHealthCheck` is wired. *Verify* on your branch: some projects patch commons via a local fork. |
| Loader | `AttributeTestStabilityContentLoader` implementing `MultilevelLoadContentStrategy` (see `../service-api/src/main/java/com/epam/ta/reportportal/core/widget/content/MultilevelLoadContentStrategy.java`). When `currentLevel < attributeKeys.size()` → return `RESULT` = list of **summary** rows; at leaf → return test rows + any `uniqueId` list for “open all in list”. |
| Validator | `AttributeTestStabilityContentValidator` implementing the same multilevel pattern as the component health check validator. |
| Repository | `WidgetContentRepository` + `WidgetContentRepositoryImpl`: add `attributeTestStabilitySummary(...)` and `attributeTestStabilityDetail(...)`. Reuse the same `Filter`/`Sort` build as `ComponentHealthCheckContentLoader`. |
| DTOs | e.g. `AttributeTestStabilitySummaryContent` (per-row aggregates + `attributeValue`); leaf row type with `uniqueId`, `name`, `passCount`/`failCount` if needed, `classification`, `transitions`, `flakinessPercent`. |
| Post-processor / materialization | If you need a materialized table later for huge data, add a `MaterializedWidgetType` sibling **only** after baseline works on prod-sized DB. |

## 3. SQL / performance (high level)

- **Phased approach**: ship correct SQL on top of existing indexes (`launch`, `test_item` by `unique_id` + `launch_id`, time indexes) first; add **optional** partial indexes or a pre-aggregated table only if `EXPLAIN` on prod-size data requires it.
- **Structure**: CTEs for (a) filtered launch ids, (b) last-10 per launch name via `row_number() over (partition by project_id, name order by start_time desc nulls last, id desc)`, (c) join to leaf `test_item` rows with `unique_id` and status, (d) `array_agg` / window **ordered by launch start time** to compute transitions in SQL, or **aggregate in Java** if clearer—cap row volume with filter + `limit` at leaf.
- **Never** do what hurt on 6.0: unbounded scan of all `test_item` without filter pushdown. Always constrain by the widget’s `Filter` on `Launch` first.

## 4. API response shape (for UI)

- **Summary** (`result`): `[{ "attributeValue": "...", "passedCount", "failedCount", "flakyCount", "transitionalCount", "switchCount", "flakinessPercent", "total" }, ...]`
- **Leaf**: `{ "stability": [ { "uniqueId", "name", "classification", "transitions", "flakinessPercent", ... } ] }` — align key names with existing multi-level widget consumers (`RESULT`, `LATEST_OPTION`, `latestLaunch` as needed).
- **Links**: the UI can build deep links the same way `componentHealthCheck/groupsSection/groupItem/groupItem.jsx` uses `getSpecificTestListLink` + `Link target="_blank"`. The backend can optionally return **ready-made path/query** fragments per cell to keep the client thin.

## 5. Frontend (service-ui)

- `widgetTypes.js` + `messages.js` + `widgets.jsx` + `multiLevelWidgets/index.js` + `utils.js` registration.
- New folder `attributeTestStability/`: table with **sortable** numeric headers; every **count** is an `<a>` or button calling `window.open(url, '_blank', 'noopener,noreferrer')` to the test list filtered to the set that contributed that count (use query params the standard Log/Test items page understands—mirror component health / flaky widgets).
- Avoid nesting `TestsTableWidget` in a way that causes zero-height scroll (noted in REBUILD_PLAN for 6.0); use a flat table for leaf rows.

## 6. Open decisions (close before coding SQL)

1. **Launch grouping key**: `name` + `project_id` is the usual “same launch line” for reruns; confirm with a sample of `launch` rows in your DB (`uuid` / `id` are per-run).
2. **“Switch” column** at group level: sum of per-test `transitions` vs average (PRD §7).
3. **Flakiness % at group level**: mean of per-test `flakinessPercent` or transition-weighted.
4. **Commons JAR** contains `WidgetType` enum: confirm whether you add the enum in a **forked** `commons-dao` / `commons` or only use stringly-typed widget type in API (validator allowlist is enough for REST if enum can’t be extended without fork).

## 7. Reference implementation (6.0 — behavior to avoid or replace)

- In the old workspace `reportportal-dev`, see `service-api/.../AttributeTopTestCasesContentLoader.java` and `AttributeFlakyTestsContentLoader.java` — the new widget replaces both with PRD-accurate semantics and bounded queries.
