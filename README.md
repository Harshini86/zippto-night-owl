# Zippto Night Owl — 8-Week Diagnostic & CFO Turnaround Plan

**Author:** Harshini Karthikeyan  
**Date:** December 26, 2026  
**Live Tableau Public Dashboard:** [Zippto Night Owl — Executive Dashboard](https://public.tableau.com/views/zippto_night_owl/ZipptoNightOwl-ExecutiveDashboard)  
**GitHub Repository:** [Harshini86/zippto-night-owl](https://github.com/Harshini86/zippto-night-owl)

![Zippto Night Owl Executive Dashboard](dashboard/zippto_night_owl_dashboard.png)

---

## Executive Summary

Over the 8-week post-launch period (**Sep 28 – Nov 22, 2026**, Weeks 9–16), **Zippto Night Owl** (12–4 AM across 16 stores in 4 cities) generated **29,343 delivered orders** (`16.89%` post-launch share) with an **85.72% repeat rate** and **zero daytime cannibalization** — yet posted a **-₹6.32L contribution margin (`-₹41.05L/yr` annualized)**.

Two structural issues explain the loss:
1. **Unfunded fixed store cost:** Each night-enabled store incurs `₹2,300/store-night` (`₹20.61L` across `896` store-nights), turning a positive variable margin (**`+₹48.71`/order**) into **`-₹21.52`/order**.
2. **Margin-destroying free delivery:** In the 42,000-user A/B test, waiving the `₹25` delivery fee lifted orders/user by **`+14.85%`** (`0.650 → 0.747`, `p < 0.001`) but slashed variable CM/user by **`-30.96%`** (`₹40.30 → ₹27.82`, `p < 0.001`), waiving **`₹3.94L`** in fees.

**Recommendation:** End free delivery immediately, **keep Bengaluru only**, exit Hyderabad and Gurugram, and place Mumbai on a conditional pause/review. At control-group paid-delivery rates, **Bengaluru alone flips 8-week Night CM from `-₹6.32L` to `+₹0.75L` (`+₹4.90L/yr`)** — a **`+₹7.07L` 8-week swing (`+₹45.95L/yr`)**.

---

## Key Metrics Snapshot

| Metric | Value | Notes |
| --- | --- | --- |
| Clean Dataset Scope | `325,642` clean orders (`316,981` delivered) | From `340,249` raw rows; `3,702` dupes & `900` test orders removed; IST normalized |
| Analysis Window | 16 weeks (Aug 3 – Nov 22, 2026) | Pre-launch: Wk 1–8 · Post-launch: Wk 9–16 (56 nights) |
| Post-Launch Night Orders | `29,343` (`16.89%` share) | Day stayed flat at `~17.7K–18.2K`/wk (`287,638` delivered across 16 wks) |
| Night Repeat Rate | `85.72%` | Strong core retention |
| 8-Week Night CM | **`-₹6.32L`** (`-₹6,31,515`) | Annualized: **`-₹41.05L/yr`** |
| Unit Economics (Night vs. Day) | `-₹21.52` vs. `+₹97.17` CM/order | Night: `₹113.71` Net Rev · `₹48.71` Var CM · `-₹70.23` Fixed Cost |
| Free-Delivery Test (42,000 users) | `+14.85%` orders / `-30.96%` CM/user | Control `20,902` vs. Treatment `21,098`; `₹3.94L` fees waived (`p < 0.001`) |
| Projected Bengaluru-Only (No FD) | **`+₹0.75L`** / 8 wks (`+₹4.90L/yr`) | `42.6` vs. `37.2` breakeven orders/store-night |

---

## City-Level Performance & No-Free-Delivery Breakeven

| City (4 Stores Each) | Actual 8-Wk Night CM | Projected Orders / Store-Night (Control) | Breakeven / Store-Night | Projected 8-Wk CM (No FD) | Action |
| --- | ---: | ---: | ---: | ---: | --- |
| **Bengaluru** | `-₹17,816` | **42.6** | **37.2** | **`+₹75,430`** | **Keep** |
| **Mumbai** | `-₹84,422` | 36.7 | 37.1 | `-₹6,086` | Pause / Watch (0.4 short) |
| **Hyderabad** | `-₹2,63,896` | 21.5 | 36.3 | `-₹2,10,871` | **Exit** |
| **Gurugram** | `-₹2,65,381` | 21.1 | 37.7 | `-₹2,26,502` | **Exit** |
| **Total (16 Stores)** | **`-₹6,31,515`** | — | — | `-₹3,68,029` *(all 4 kept)* | **Keep Bengaluru only → `+₹75,430`** |

*Store highlight:* Only **1 of 16 stores** turned profitable under current pricing: **`SBEN01` (`+₹637`)**. Hyderabad and Gurugram together drove **83.8%** (`-₹5,29,277`) of total night losses.

### Additional Operational Diagnostics
* **SLA Paradox:** Night orders hit **`80.3%`** on-time delivery vs. **`66.6%`** during daytime — driven by a looser **`15-min` night SLA** (`12.5 min` avg) versus **`10-min` day SLA** (`9.1 min` avg), not faster fulfillment.
* **Refund Driver Check:** Night refunds account for **`2.72%` of GMV** vs. **`1.81%`** daytime, yet **on-time night orders (`4.68%`) refund slightly more than late ones (`4.40%`)** — ruling out delivery lateness as the primary refund cause.

---

## Repository Structure

```text
zippto-night-owl/
├── sql/
│   ├── 01_audit.sql             # Bronze load & data quality audit checks (1–10)
│   ├── 02_clean.sql             # Silver dedup, test-order filter, IST normalization & refunds
│   ├── 03_answers.sql           # Gold fact/spine build & Q1–Q12 business answers
│   └── 04_deepdive_and_marts.sql# Deep-dive diagnostics & aggregated mart exports
├── scripts/
│   └── analyze_stats.py         # A/B test checks (SRM, Welch t-test, Mann-Whitney) & CFO scenarios
├── dashboard/
│   └── zippto_night_owl_dashboard.png  # Exported Tableau Public executive dashboard
├── ai_log.md                    # AI assistance & verification log
├── .gitignore                   # Excludes raw data, DuckDB file, temp files & .twbx extracts
└── README.md                    # Project overview, findings & reproduction steps
```

> **Data Exclusion Notice:** Raw source datasets (`data/raw/`), the local DuckDB database (`data/zippto.duckdb`), Tableau extract exports (`data/mart/`, `data/tableau/`), and the packaged `.twbx` archive are intentionally excluded from this public repository.

---

## Interactive Dashboard Views (Tableau Public)

Explore all 5 views live: **[Zippto Night Owl — Executive Dashboard](https://public.tableau.com/views/zippto_night_owl/ZipptoNightOwl-ExecutiveDashboard)**

1. **Weekly Demand (Weeks 1–16):** Flat daytime volume post-launch confirms zero cannibalization.
2. **Unit Economics per Order:** Day vs. Night Net Rev, Var CM, Fixed Store Cost (`₹2,300`/store-night), and Final CM.
3. **Store-Level Night P&L:** Ranks all 16 stores (`SBEN01 +₹637` down to `SHYD00 -₹67,813`).
4. **City Breakeven Without Free Delivery:** Control-rate demand vs. store-night breakeven thresholds.
5. **Free-Delivery A/B Test:** Order lift (`+14.85%`) vs. margin erosion (`-30.96%`) across `42,000` assigned users.

---

## How to Reproduce Locally

1. Clone this repository:
   ```bash
   git clone [https://github.com/Harshini86/zippto-night-owl.git](https://github.com/Harshini86/zippto-night-owl.git)
   cd zippto-night-owl
   ```
2. Place the Zippto v1.1 source files (`orders.csv`, `customers.csv`, `stores.csv`, `riders.csv`, `experiment_assignment.csv`, `cost_sheet.json`, `cost_rider_by_hour.csv`) locally inside `data/raw/` (ignored by Git).
3. Run `sql/01_audit.sql` through `sql/04_deepdive_and_marts.sql` sequentially in **DuckDB** (`data/zippto.duckdb`) to rebuild Bronze/Silver/Gold tables and mart CSVs.
4. Run `python3 scripts/analyze_stats.py` to reproduce SRM, Welch t-test, Mann-Whitney checks, and city breakeven scenarios.
5. View the published interactive dashboard directly on [Tableau Public](https://public.tableau.com/views/zippto_night_owl/ZipptoNightOwl-ExecutiveDashboard).