# Test stability (flakiness) widget — requirements and behavior

## Purpose

Summarize how stable automated tests are across **logical launches** (distinct stored launch names) and recent **executions per launch**, using the same filter context as other dashboard widgets (e.g. Component health check).

## Classification bands

There is no **PASSED** band — consistently passing tests are **STABLE**.

| Band | Rule |
|------|------|
| **FLAKY** | Mixed outcomes (≥2 different statuses among PASSED/FAILED/SKIPPED) **and** flakiness score **≥ 0.4** |
| **TRANSITIONAL** | Mixed outcomes **and** ≥1 transition **and** score **< 0.4** |
| **FAILED** | Not mixed **and** latest execution is **FAILED** |
| **STABLE** | Not mixed **and** latest is PASSED or SKIPPED |

**Flakiness score** = `transitions / (M − 1)` on the combined per-launch window timeline (M = executions in window).

## Core definitions

| Term | Meaning |
|------|--------|
| **Latest launches only** (default **on**) | **Membership** for row counts: latest `launch.id` per `launch.name` (Launches page parity). **History** for transitions: still uses last **N launch instances** per name. |
| **Last N executions per launch** | Widget `itemsCount` (default 10): per **logical launch name** (`launch.name`), the last N **pipeline runs** (launch instances) of each test feed the transition timeline. |
| **Logical launch** (windows & drill-down rows) | Grouped by **`launch.name`** (trimmed). If the name is blank, fallback key `launchId:{id}`. |
| **Launches column** | **Distinct logical launch keys** for that test. With merge **off**, each row is one launch × test case. |
| **Merge by test name** | Default **off** for Launches TOTAL parity. When **off**, one row per **physical launch × `unique_id`** (totals align with **summing** each launch’s TOTAL). When **on**, same **`test_item.name`** collapses into one row (`tn:` + SHA-256 of normalized name). |
| **Transitions** | Count of consecutive status changes among PASSED, FAILED, SKIPPED on the combined timeline. |
| **Flakiness %** | `transitions / (M − 1)` × 100 after per-launch execution windows. |

## Launches page parity (filter 1251, voice)

| Source | Count | Meaning |
|--------|-------|---------|
| Launches grid | **85** launches | One latest run per distinct `launch.name` |
| Sum of **TOTAL** column | **1275** | `statistics$executions$total` across those 85 launches |
| Widget (latest only, merge **off**, MODULE voice) | **~1268** | One row per `launch_id × unique_id` (±7 vs TOTAL: leaf type / stats nuance) |
| Widget (merge **on**, old multi-instance scope) | **765** module | Distinct normalized test **titles** |

**Merge ON does not produce 1275.** It collapses duplicate titles across launches (~734–765 unique names).

## Gap 1: Module total vs sum of SUB_MODULE totals (merge ON)

When **merge by test name** is **on**, the **MODULE** row dedupes titles globally; each **SUB_MODULE** row classifies only its own launches. The same title in two sub-modules is counted **twice** in the sub-module sum.

Example (filter 1251, last 10 instances per name, merge ON, voice):

| Level | Total tests |
|-------|-------------|
| MODULE `voice` | **765** |
| Sum of SUB_MODULE rows | **801** |
| Gap | **36** (= tests spanning two SUB_MODULEs) |

### Merge key logic

| Setting | Classification key | Same title in 2 launches |
|---------|-------------------|--------------------------|
| Merge **OFF** | `launchId` + `unique_id` | **2 rows** |
| Merge **ON** | `tn:` + SHA-256(normalized name) | **1 row** at MODULE level |

### 36 spanning tests (35 + 1)

| SUB_MODULE pair | Count | Examples |
|-----------------|-------|----------|
| `callback-settings` + `inqueue-callback` | **35** | “Verify callback calls should be dial in timings…”, “Verify Callback Setting tab should be visible…” |
| `outbound-campaigns` + `suppression-list` | **1** | “Ability to choose suppression list on campaign” |

With **latest launches only** + merge **off**, module and sub-module totals **align** (each launch belongs to one SUB_MODULE).

## Widget vs Launches grid

- **Merge OFF + latest launches only** → group totals ≈ sum of Launches **TOTAL** (~1275).
- **Merge ON** → fewer rows (unique titles); sub-module sums may exceed module row when titles span sub-modules.
- Leaf table shows **Launch** (pipeline name) per row when merge is off.

## Manual verification (local)

1. Dashboard `#default_personal/dashboard/1575`, widget 1582.
2. MODULE `voice` **Total tests** ≈ **1275** (±7) with latest-only + merge off.
3. Sum of SUB_MODULE **Total tests** equals MODULE row.
4. Leaf rows show launch name; open link goes to that launch’s test item.

## Automated tests

- `commons-dao`: `TestStabilityFlakinessClassifierTest`
- `service-api`: `TestStabilityFlakinessMultilevelContentLoaderTest` (cross-sub-module + launch scope)
