# Test stability / flakiness — **full requirements** (pre-implementation)

Source: CCAAS PDF *Test Stability Classification & Flakiness Definition* + in-repo clarifications (`WIDGET_PRD.md`, `WIDGET_DESIGN.md`) + **FINAL execution window** (user message, 2026).

**No implementation should start** until the three confirmation questions in §4 are answered in writing, plus **SKIP** handling in §3.

---

## 1. Execution window (final — this supersedes earlier ambiguity)

- The widget uses the **dashboard launch filter** to scope which launches (and their test items) are in play.
- The numeric control (today labeled **“Launches count”** / `itemsCount` in the flaky widget) is repurposed to mean **N = “most recent N executions / runs per launch”** (per launch, not the old TOP-50 row cap).

**Algorithm (conceptual):**

1. From the **filtered** scope, collect **all unique launches** (e.g. l1 … lk — uniqueness rule TBD in SQL: by `name`+`project_id` and/or by `id` as per RP model).
2. For **each** of those launches, take **its own most recent N executions** (N default **10**; ordering by launch `start_time` / `number` / `id` as per schema).
3. The **total execution window** is the union of all those per-launch slices. Example: 100 unique launches × N=10 → **up to 1000 execution points** in the window (1000 “slots” to pull test results from; actual rows depend on the data model).
4. For each test (`unique_id`), collect **all** of that test’s **Pass / Fail** outcomes that appear in those execution records, ordered in **chronological** order (global order: launch time, then order within launch as needed).

---

## 2. Per-test classification (per `unique_id`)

Let **M** = number of times this test **ran** in the window (appears in the sequence above; M can differ per test).

- If **M < 2** → transitions = 0, flakiness score = 0 (or N/A; product edge case: single-run tests).
- **Transitions** = number of **consecutive** result **changes** along that test’s ordered sequence (only **Pass** and **Fail** if §3.1; see §3.2 for SKIP).
- **Flakiness score** = transitions / (M − 1) when M ≥ 2.  
- **Flakiness %** = score × 100.  
- Threshold: **Flaky** if mixed **Pass & Fail** and score **≥ 0.4**; **Transitional** if mixed and score **< 0.4**. Pure all-Pass or all-Fail → **Passed** or **Failed** with 0 transitions.

**Categories (mutually exclusive):**

| Category | Rule |
|----------|------|
| **Passed** | All M = Pass, transitions 0 |
| **Failed** | All M = Fail, transitions 0 |
| **Flaky** | Mixed, score ≥ 0.4 |
| **Transitional** | Mixed, score < 0.4 |

---

## 3. SKIP / non–Pass-Fail outcomes

- The **PDF** focuses on **Pass / Fail** only.
- **Decision required before coding** (see §4.4):
  - **Option A (PDF-strict):** Build the per-test sequence from **only** PASSED and FAILED executions; M and transitions are P↔F only. Other statuses (e.g. SKIPPED) are **omitted** from the sequence.
  - **Option B (extended):** SKIPPED participates as its own state; transitions count any change (e.g. P↔S, S↔F); M includes skip rows. Must match how ReportPortal encodes “skip” on `test_item`.

*Recommendation for v1:* **Option A** unless you explicitly need multi-state like the old 6.x narrative — less ambiguity, matches PDF, simpler SQL.

---

## 4. Widget experience (agreed)

1. Same as §2, **per test** over the window in §1.  
2. **One** widget type experience: **dashboard filter** + **options** (attribute keys, N, any knobs in `WIDGET_DESIGN.md` §6).  
3. **Multi-level** drill on attribute key(s); each level: counts for all **four** categories + total transitions (“switches”) + aggregate % (exact aggregate rule per `WIDGET_DESIGN.md` open points).  
4. **All numeric columns sortable** at every level.  
5. **Every count is a link** → `window.open` to the matching test list (same pattern as other multilevel widgets).  
6. **Leaf:** detailed list: classification, M, transitions, flakiness %, and **ideally the execution sequence** (not only aggregates).  

---

## 5. Product / implementation approach

- **No second `widgetType`** if avoidable.  
- **Evolve** `flakyTestCases` (Flaky test cases / TOP-50): reuse and extend `FlakyTestCasesTableControls`, replace/refactor `FlakyCasesTableContentLoader` + new SQL + multilevel UI.  
- **Labels & validation** must match **N = executions per launch** and the §1 window; **backward compatibility** for saved dashboard widgets (see §6).  
- **Gallery copy** (see confirmation Q3) may be updated in `messages.js` only — same `widgetType` string in API.

---

## 6. Confirmation questions (answer before first commit)

1. **N = 10** — fixed, or **configurable** in the UI (same numeric field, bounds e.g. 2…30)?  
2. **Existing dashboards** using flaky test cases: **unchanged behavior until the widget is re-saved** (loader branches on `contentParameters` / `widgetOptions` version), or is a **one-time breaking** change acceptable?  
3. **Gallery** string: keep **“Flaky test cases (TOP-50)”** or rename (e.g. **“Test stability (flakiness)”**)?  
4. **SKIP:** confirm **Option A** or **Option B** in §3.

**Recommended defaults (for sign-off if you do not want to micro-decide):**  
(1) Configurable N, default 10, bounds 2…30.  
(2) Backward compatible: v1 / legacy mode for old JSON until re-save.  
(3) Rename to “Test stability (flakiness)” + update description; drop misleading “TOP-50” in copy if we no longer cap that way.  
(4) Option A (P/F only in sequence) unless you require skip-aware transitions.

---

## 7. Checklist (engineering)

| ID | Item |
|----|------|
| R1 | Window §1 + classification §2 |
| R2 | Multilevel + sort + links + leaf detail §4 |
| R3 | Single widget type `flakyTestCases` §5 |
| R4 | Backward compatibility strategy §5–6 |
| R5 | Filter-first, bounded SQL (`WIDGET_DESIGN`) |

---

*Implementation tracks this file + `WIDGET_PRD.md` + `WIDGET_DESIGN.md` + PDF. Update this file if product decisions change.*
