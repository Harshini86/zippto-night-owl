# AI Usage Log — Zippto Night Owl

**Workflow approach:** AI assisted with SQL/Python boilerplate, edge-case auditing, and statistical script drafting. Every transformation, QA check, and business conclusion was executed locally in DuckDB and Python 3.14 on macOS and verified against terminal outputs before committing. Deep line-by-line review of the final codebase is scheduled after submission.

---

## Stage 1 — Bronze Loading & Data Quality Audit (`7e93b8c`)
* **AI used for:** Drafting `sql/01_audit.sql` Checks 1–10 (`GROUP BY ALL`, `COALESCE` null-safe mismatch checks, `TRY_CAST` validation, and refund/parent linkage tests).
* **How outputs were verified:** Ran each query directly in DuckDB against `data/raw/` (`all_varchar=true` to prevent silent schema coercion) and inspected terminal outputs.
* **Key traps caught & decisions made:**
  * Found **3,702 duplicate order IDs** (`340,249` raw rows vs. `339,116` distinct full rows vs. `336,547` unique `order_id`s): **1,133 exact copies** + **2,569 disguised duplicates** differing only on `city` spelling, UTC vs. IST `created_at`, and `source_system`. Rejected naive `SELECT DISTINCT *`.
  * Confirmed **0** money/status conflicts inside duplicate pairs, and **0** timestamp disagreements after shifting `legacy_pos` UTC strings by `+5h 30m` to IST.
  * Locked **Q11** on raw Bronze before deduplication: **102,224 raw UTC rows** (100% `legacy_pos`, all containing `T` and `Z`, `0` unparseable timestamps).
  * Found **13 dirty `city` strings** mapping to 4 cities — including **20,665 rows with trailing spaces** (`|bengaluru |`, `|hyderabad |`), forcing `LOWER(TRIM(city))` instead of `LOWER(city)`.
  * Confirmed **917 raw test rows** (all `gmv = 1.0`, `0` test refunds) and **10,005 unique `-R` refunds** (`9,939` partial). Proved **4,303 refunds (43.0%) flip between night and day** if evaluated on `REFUNDED.created_at` instead of parent `order_id` timestamp.
  * Verified **0** orphan stores/riders, **0** city mismatches vs. store, and that all **900** deduped missing customer/experiment joins belong exclusively to `is_test = true`.
  * Confirmed **56 pre-launch days** (`2026-08-03`–`2026-09-27`, `0` night orders) and **56 post-launch nights** (`2026-09-28`–`2026-11-22`). Only `REFUNDED` logs spilled into `2026-11-23`.

---

## Stage 2 — Silver Cleaning & Reconciliation (`a45e1fa`)
* **AI used for:** Structuring `sql/02_clean.sql` (two-stage standardization → `ROW_NUMBER()` deduplication → parent-linked `silver.refunds` and `silver.orders_clean` tables + QA assertions).
* **How outputs were verified:**
  * Checked `dup_left = 0` and `0` `NULL`s on `discount`, `delivery_fee`, `promised_minutes`, and delivered `delivered_minutes`.
  * Reconciled counts: `340,249` raw − `3,702` dupes − `900` test orders = **`325,642`** clean orders (**`316,981` delivered** + **`8,661` cancelled**), **`10,005`** matched refunds (`0` unmatched).
  * Verified `REFUNDED` rows carry `sum_disc = 0.0` and `sum_fee = 0.0` (GMV reversals only).
  * Reconciled money to the paisa: `₹179,631,206.20` gross delivered GMV + `(-₹3,374,553.45)` refunds = **`₹176,256,652.75`** net delivered GMV.
* **Key design decision:** Attached every `-R` refund onto its parent order row in `silver.orders_clean` so downstream Gold queries cannot accidentally group refunds by refund log time.

---

## Stage 3 — Gold Facts, Q1–Q12 Answers & Deep-Dive Marts (`b5846e2`, `e50446e`)
* **AI used for:** Building `gold.fact_orders`, the complete `16 night stores × 56 nights = 896` store-night calendar spine (`gold.store_night_daily`), Q1–Q12 queries (`sql/03_answers.sql`), diagnostic breakdowns, and CSV exports to `data/mart/` (`sql/04_deepdive_and_marts.sql`).
* **How outputs were verified:** Confirmed `fact_orders_rows = 325,642`, `0` `NULL` joins across `stores`, `customers`, `experiment`, and `cost_rider_raw`, and exported CSVs to bypass DuckDB terminal column truncation (`…`).
* **Analytical nuance added beyond literal prompt:**
  * Reported Q6/Q7 using the exact `cost_sheet.json` formula (`22% × (GMV − discount) + fee`) alongside two refund sensitivities (`22%` margin on net GMV, and `100%` refund hit).
  * Surfaced the **SLA paradox** in Q5 (night `80.31%` on-time vs. day `66.58%` only because night SLA is `15` min vs. day `10` min; actual night delivery is `3.4` min slower).
  * Checked **late vs. on-time refunds**: night refunds hit on-time orders (`4.68%`) slightly more than late orders (`4.40%`), ruling out delivery latency as the primary refund driver.
  * Checked **cannibalization**: post-launch weekly day orders rose slightly (`17,907` → `18,048`/wk average).

---

## Stage 4 — Python Statistical Tests & CFO Scenarios (`e318eef`)
* **AI used for:** Drafting `scripts/analyze_stats.py` using pure Python 3.14 standard library (`csv`, `math`, `collections`) for exact SRM chi-square, city balance, Welch t-tests with delta-method lift CIs, tie-corrected Mann-Whitney U, and city counterfactual P&L modeling.
* **How outputs were verified:** Cross-checked order totals (`13,589 + 15,754 = 29,343`) and `Q12` means (`0.6501` vs. `0.7467`, `+14.85%` exact vs. `14.86%` from 6-dp rounded SQL) against DuckDB Gold outputs; confirmed 1-rupee rounding difference between sum of rounded SQL city losses (`-₹631,514`) and unrounded Python total (`-₹631,513`).
* **Key findings locked:**
  * SRM PASS (`20,902` vs. `21,098`, `chi2 = 0.9147`, `p = 0.3389`), city balance PASS (`p = 0.4925`), pre-launch A/A PASS (`p = 0.8257`), day spillover null (`p = 0.2752`).
  * Free delivery lifted orders/user **`+14.85%`** (`95% CI: +9.99% to +19.72%`, `p = 1.644e-10`; Mann-Whitney `z = 2.408`, `p = 1.605e-2`) without moving buyer conversion (`21.18%` vs. `21.53%`, `p = 0.3773`), waiving **`₹393,850`** in fees and reducing variable CM/user by **`-30.96%`** (`₹40.30` → `₹27.82`, `p = 4.114e-48`, `-₹263,248` arm impact).
  * Scenario modeling showed ending free delivery + keeping Bengaluru (`+₹75,430` / 8 wk; `+₹490,296` annualized) flips Night Owl profitable vs. status quo (`-₹631,513` / 8 wk; `-₹4,104,837` annualized).

---

## Stage 5 — Dashboard, CFO Memo & README (Pending)
* To be appended once `scripts/build_dashboard.py`, `docs/cfo_memo.md`, and `README.md` are generated and verified.
