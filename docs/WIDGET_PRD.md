# Test Stability Classification & Flakiness — Widget PRD

Source: `CCAAS-Test Stability Classification & Flakiness Definition-240426-124632.pdf` (in `~/Downloads`).

This is the authoritative requirement for the new widget we're building in this workspace. The existing `attributeTopTestCases` and `attributeFlakyTests` widgets on the 6.0 branch will be **replaced** by a single PRD-accurate multi-level widget.

---

## 1. Test-case classification

Over the last **N = 10** executions of each test case (matched by `unique_id`), every test case belongs to exactly one of four categories:

| Category | Definition |
| --- | --- |
| **Passed** (stable pass) | All executions = `PASSED`. Transitions = 0. |
| **Failed** (stable fail) | All executions = `FAILED`. Transitions = 0. |
| **Flaky** | Mixed outcomes AND Flakiness Score ≥ 0.4 |
| **Transitional** | Mixed outcomes AND Flakiness Score < 0.4 |

The four categories are mutually exclusive and collectively exhaustive:

```
T = Passed + Failed + Flaky + Transitional
```

---

## 2. Key definitions

### 2.1 Execution window
Each test case is evaluated over the **last 10 executions** within the launches matched by the widget's filter. The window slides as new launches arrive.

### 2.2 Transitions
A transition occurs when the result changes between two consecutive runs:
- `PASS → FAIL`
- `FAIL → PASS`
- Per the PRD's example rubric, `PASS → SKIP → FAIL` counts as **two** transitions (SKIPPED executions are part of the timeline, not dropped).

### 2.3 Total possible transitions
For N executions: `Total Possible Transitions = N − 1`. For N = 10 → 9 possible transitions.

---

## 3. Flakiness calculation

```
Flakiness Score = Transitions / (N − 1)
Flakiness %     = Flakiness Score × 100
```

### 3.1 Threshold

A test case is **Flaky** iff `Flakiness Score ≥ 0.4` (equivalently `Transitions ≥ ceil(0.4 × (N − 1))` = `≥ 4` for N = 10).

### 3.2 Interpretation table (N = 10)

| Transitions (out of 9) | Flakiness % | Classification |
| --- | --- | --- |
| 0 | 0% | Passed or Failed (see §1) |
| 1 – 3 | 11 – 33% | Transitional |
| ≥ 4 | ≥ 44% | Flaky |

---

## 4. Final classification logic (per test case)

```
if all executions == PASS:
    category = Passed
elif all executions == FAIL:
    category = Failed
else:
    transitions = count_transitions(executions)
    score = transitions / (N - 1)
    if score >= 0.4:
        category = Flaky
    else:
        category = Transitional
```

---

## 5. Widget behaviour (user-specified additions to the PRD)

1. **One multi-level widget**, single filter input. Replaces both `attributeTopTestCases` and `attributeFlakyTests`.
2. **Scope**: each matching launch contributes its last 10 executions; test cases from those 10 executions per launch feed the classification.
    - Example: filter matches 2 launches with 10 test cases each → `2 × 10 × 10 = 200` execution rows → 20 test cases classified.
3. **Columns at each level**: `Passed`, `Failed`, `Flaky`, `Transitional` plus their **sum / average / percentage / switch (transition count)** aggregates per level.
4. **Sortability**: every numeric column at every drill level must be sortable asc/desc.
5. **Hyperlinked numbers**: clicking any number at any level opens the corresponding filtered test-case list **in a new tab** (`window.open(..., '_blank', 'noopener,noreferrer')`).
6. **Leaf level**: the deepest drill must show the test-case list (not just numbers), with the same sort + hyperlink semantics.

---

## 6. Worked example (from the PRD)

| Test Case | Executions | Transitions | Flakiness % | Classification |
| --- | --- | --- | --- | --- |
| TC1 | `P P P P P` | 0 | 0% | Passed |
| TC2 | `F F F F F` | 0 | 0% | Failed |
| TC3 | `F F F P P P` | 1 | 11% | Transitional |
| TC4 | `P F P F P F` | 5 | 55% | Flaky |

Note: TC3 and TC4 in the PDF have fewer than N executions; the classification logic should still apply using `N_actual - 1` as the denominator when a test hasn't yet accumulated 10 executions, otherwise fall back to `N = 10`.

---

## 7. Open questions to validate during design (§3 of REBUILD_PLAN)

- **Attribute multi-level drill**: the user's existing widgets drill by `launch_attribute` keys. Does this widget continue that pattern (summary level grouped by attribute-value → leaf = test cases) or is a flat list sufficient?
- **"switch" column**: is this the raw transition count per group, or an average? (The PRD defines transition count per test; the user mentioned "switch" as a column alongside sum/avg/percentage, so most likely this is the **sum of transitions across tests in the group**.)
- **`SKIPPED` handling**: confirm the PRD's intent that SKIPPED executions are part of the timeline (creates extra transitions), which differs from the legacy `flakyCasesStatistics` that excludes them.
- **Sort default**: Flaky % descending? Failed descending?
