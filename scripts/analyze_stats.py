import csv
import math
from collections import Counter, defaultdict

DATA_PATH = "data/mart/exp_user_city.csv"
STORE_FIXED_PER_CITY = 4 * 56 * 2300.0  # 4 night stores x 56 nights x Rs 2,300 = Rs 515,200


def mean_var(vals):
    n = len(vals)
    m = sum(vals) / n
    v = sum((x - m) ** 2 for x in vals) / (n - 1)
    return n, m, v


def chi2_df1_p(chi2):
    return math.erfc(math.sqrt(chi2 / 2.0))


def chi2_df3_p(chi2):
    return math.erfc(math.sqrt(chi2 / 2.0)) + math.sqrt(2.0 * chi2 / math.pi) * math.exp(-chi2 / 2.0)


def welch_test(c_vals, t_vals):
    nc, mc, vc = mean_var(c_vals)
    nt, mt, vt = mean_var(t_vals)
    diff = mt - mc
    se = math.sqrt(vc / nc + vt / nt)
    t_stat = diff / se
    p_val = math.erfc(abs(t_stat) / math.sqrt(2.0))
    ci_lo, ci_hi = diff - 1.959964 * se, diff + 1.959964 * se
    # Delta-method 95% CI for % lift = (mt / mc - 1) * 100
    ratio = mt / mc
    se_ratio = ratio * math.sqrt((vt / nt) / (mt ** 2) + (vc / nc) / (mc ** 2))
    lift_pct = (ratio - 1.0) * 100.0
    lift_lo = (ratio - 1.959964 * se_ratio - 1.0) * 100.0
    lift_hi = (ratio + 1.959964 * se_ratio - 1.0) * 100.0
    return {
        "n_c": nc, "n_t": nt, "mean_c": mc, "mean_t": mt,
        "diff": diff, "se": se, "t": t_stat, "p": p_val,
        "ci_lo": ci_lo, "ci_hi": ci_hi,
        "lift_pct": lift_pct, "lift_lo": lift_lo, "lift_hi": lift_hi,
    }


def mann_whitney_u(c_vals, t_vals):
    cc = Counter(c_vals)
    ct = Counter(t_vals)
    nc, nt = len(c_vals), len(t_vals)
    n_tot = nc + nt
    all_keys = sorted(set(cc) | set(ct))
    cum = 0
    r_t = 0.0
    tie_sum = 0
    for k in all_keys:
        tk = cc[k] + ct[k]
        avg_rank = cum + (tk + 1) / 2.0
        r_t += ct[k] * avg_rank
        tie_sum += tk ** 3 - tk
        cum += tk
    u_t = r_t - nt * (nt + 1) / 2.0
    mu = nc * nt / 2.0
    var = (nc * nt / 12.0) * ((n_tot + 1) - tie_sum / (n_tot * (n_tot - 1)))
    z = (u_t - mu) / math.sqrt(var)
    p = math.erfc(abs(z) / math.sqrt(2.0))
    return u_t, z, p


def main():
    rows = []
    with open(DATA_PATH, newline="") as f:
        for r in csv.DictReader(f):
            r["pre_orders"] = int(r["pre_orders"])
            r["day_orders"] = int(r["day_orders"])
            r["night_orders"] = int(r["night_orders"])
            r["night_gmv"] = float(r["night_gmv"])
            r["night_deliv_fee"] = float(r["night_deliv_fee"])
            r["night_refunds"] = float(r["night_refunds"])
            r["night_cm_var_gross"] = float(r["night_cm_var_gross"])
            r["night_cm_var_net22"] = float(r["night_cm_var_net22"])
            r["night_cm_var_fullref"] = float(r["night_cm_var_fullref"])
            rows.append(r)

    ctrl = [r for r in rows if r["experiment_group"] == "control"]
    treat = [r for r in rows if r["experiment_group"] == "free_delivery"]

    # 1. Sample Ratio Mismatch (50/50 split check)
    n_c, n_t = len(ctrl), len(treat)
    n_tot = n_c + n_t
    exp_n = n_tot / 2.0
    chi2_srm = (n_c - exp_n) ** 2 / exp_n + (n_t - exp_n) ** 2 / exp_n
    p_srm = chi2_df1_p(chi2_srm)
    print("=== 1. SRM CHECK (50/50 split) ===")
    print(f"control={n_c} ({100*n_c/n_tot:.3f}%), free_delivery={n_t} ({100*n_t/n_tot:.3f}%), total={n_tot}")
    print(f"chi2={chi2_srm:.4f}, p={p_srm:.4f} -> {'PASS (no SRM)' if p_srm >= 0.01 else 'FAIL (SRM detected!)'}\n")

    # 2. City randomization balance (4x2 chi-square, df=3)
    cities = sorted({r["city"] for r in rows})
    obs_city = {c: [sum(1 for r in ctrl if r["city"] == c), sum(1 for r in treat if r["city"] == c)] for c in cities}
    chi2_city = 0.0
    print("=== 2. CITY BALANCE CHECK ===")
    for c in cities:
        ctot = sum(obs_city[c])
        ec, et = ctot * (n_c / n_tot), ctot * (n_t / n_tot)
        chi2_city += (obs_city[c][0] - ec) ** 2 / ec + (obs_city[c][1] - et) ** 2 / et
        print(f"{c:10s}: ctrl={obs_city[c][0]:5d} ({100*obs_city[c][0]/ctot:.2f}%), treat={obs_city[c][1]:5d} ({100*obs_city[c][1]/ctot:.2f}%)")
    print(f"chi2(df=3)={chi2_city:.4f}, p={chi2_df3_p(chi2_city):.4f}\n")

    # 3. Pre-launch order balance (A/A sanity check) & Post-launch tests
    print("=== 3. HYPOTHESIS TESTS (Welch t-test + Delta-method Lift CI) ===")
    for label, key in [
        ("Pre-launch orders/user (A/A check)", "pre_orders"),
        ("Q12 Night orders/user (primary)", "night_orders"),
        ("Night var CM/user (gross formula)", "night_cm_var_gross"),
        ("Night var CM/user (22% net refund)", "night_cm_var_net22"),
        ("Day orders/user (spillover check)", "day_orders"),
    ]:
        res = welch_test([r[key] for r in ctrl], [r[key] for r in treat])
        print(f"{label}:")
        print(f"  ctrl={res['mean_c']:.4f}, treat={res['mean_t']:.4f}, diff={res['diff']:+.4f} "
              f"[95% CI {res['ci_lo']:+.4f}, {res['ci_hi']:+.4f}]")
        print(f"  lift={res['lift_pct']:+.2f}% [95% CI {res['lift_lo']:+.2f}%, {res['lift_hi']:+.2f}%], "
              f"t={res['t']:.3f}, p={res['p']:.3e}")

    # Non-parametric check for skewed night_orders count
    u_t, z_u, p_u = mann_whitney_u([r["night_orders"] for r in ctrl], [r["night_orders"] for r in treat])
    print(f"\nMann-Whitney U (night_orders): z={z_u:.3f}, p={p_u:.3e}")

    # 4. Night conversion rate (% placing >= 1 night order)
    c_conv = sum(1 for r in ctrl if r["night_orders"] > 0) / n_c
    t_conv = sum(1 for r in treat if r["night_orders"] > 0) / n_t
    p_pool = (c_conv * n_c + t_conv * n_t) / n_tot
    z_conv = (t_conv - c_conv) / math.sqrt(p_pool * (1 - p_pool) * (1 / n_c + 1 / n_t))
    print(f"Night buyer rate: ctrl={100*c_conv:.2f}%, treat={100*t_conv:.2f}%, "
          f"diff={100*(t_conv-c_conv):+.2f}pp, z={z_conv:.3f}, p={math.erfc(abs(z_conv)/math.sqrt(2)):.3e}")

    # Total experiment cost (variable CM destroyed by free_delivery arm)
    var_cm_loss_arm = (
        sum(r["night_cm_var_gross"] for r in treat) / n_t
        - sum(r["night_cm_var_gross"] for r in ctrl) / n_c
    ) * n_t
    waived_fees = sum(r["night_orders"] for r in treat) * 25.0
    inc_orders = (sum(r["night_orders"] for r in treat) / n_t - sum(r["night_orders"] for r in ctrl) / n_c) * n_t
    print(f"\nExperiment P&L impact (8 weeks):")
    print(f"  Incremental night orders: {inc_orders:+.0f}")
    print(f"  Delivery fees waived (Rs 25/ord): Rs {waived_fees:,.0f}")
    print(f"  Net var CM impact on treatment arm: Rs {var_cm_loss_arm:,.0f}\n")

    # 5. City-by-city metrics & Control-rate Counterfactual (Stop Free Delivery!)
    print("=== 4. CITY-BY-CITY: ACTUAL vs END FREE DELIVERY (CONTROL RATE) ===")
    city_out = []
    tot_actual_cm = 0.0
    tot_end_fd_cm = 0.0
    tot_bm_cm = 0.0
    tot_ben_cm = 0.0
    stats_out = []

    for c in cities:
        c_ctrl = [r for r in ctrl if r["city"] == c]
        c_treat = [r for r in treat if r["city"] == c]
        c_all = c_ctrl + c_treat
        actual_ord = sum(r["night_orders"] for r in c_all)
        actual_var_cm = sum(r["night_cm_var_gross"] for r in c_all)
        actual_net_cm = actual_var_cm - STORE_FIXED_PER_CITY

        ctrl_ord = sum(r["night_orders"] for r in c_ctrl)
        ctrl_var_cm_per_ord = sum(r["night_cm_var_gross"] for r in c_ctrl) / ctrl_ord
        ctrl_ord_per_user = ctrl_ord / len(c_ctrl)
        ctrl_var_cm_per_ord_net22 = sum(r["night_cm_var_net22"] for r in c_ctrl) / ctrl_ord

        proj_ord = ctrl_ord_per_user * len(c_all)
        proj_ord_per_store_night = proj_ord / (4 * 56)
        breakeven_ord_ctrl = 2300.0 / ctrl_var_cm_per_ord
        proj_var_cm = proj_ord * ctrl_var_cm_per_ord
        proj_net_cm = proj_var_cm - STORE_FIXED_PER_CITY
        proj_net_cm_net22 = proj_ord * ctrl_var_cm_per_ord_net22 - STORE_FIXED_PER_CITY

        # City-level lift test
        lr = welch_test([r["night_orders"] for r in c_ctrl], [r["night_orders"] for r in c_treat])

        tot_actual_cm += actual_net_cm
        tot_end_fd_cm += proj_net_cm
        if c in ("Bengaluru", "Mumbai"):
            tot_bm_cm += proj_net_cm
        if c == "Bengaluru":
            tot_ben_cm += proj_net_cm

        print(f"{c:10s} | lift={lr['lift_pct']:+5.2f}% (p={lr['p']:.3g}) | "
              f"actual CM=Rs {actual_net_cm:+10,.0f} | "
              f"no-FD proj ord/st/nt={proj_ord_per_store_night:5.2f} (BE={breakeven_ord_ctrl:4.1f}) | "
              f"no-FD varCM/ord=Rs {ctrl_var_cm_per_ord:5.2f} | "
              f"no-FD net CM=Rs {proj_net_cm:+9,.0f} (net22: Rs {proj_net_cm_net22:+9,.0f})")

        city_out.append({
            "city": c,
            "lift_pct": round(lr["lift_pct"], 2),
            "lift_p": f"{lr['p']:.4e}",
            "actual_night_orders": actual_ord,
            "actual_cm_gross_inr": round(actual_net_cm, 0),
            "ctrl_var_cm_per_ord": round(ctrl_var_cm_per_ord, 2),
            "breakeven_ord_per_store_night": round(breakeven_ord_ctrl, 2),
            "proj_orders_no_fd": round(proj_ord, 0),
            "proj_ord_per_store_night_no_fd": round(proj_ord_per_store_night, 2),
            "proj_cm_gross_no_fd_inr": round(proj_net_cm, 0),
            "proj_cm_net22_no_fd_inr": round(proj_net_cm_net22, 0),
        })

    print("\n=== 5. CFO 8-WEEK SCENARIO SUMMARY (GROSS FORMULA) ===")
    scenarios = [
        ("A. Status quo (keep 4 cities + 50% free delivery)", tot_actual_cm),
        ("B. Keep 4 cities, STOP free delivery (Rs 25 fee)", tot_end_fd_cm),
        ("C. Keep Bengaluru + Mumbai only, STOP free delivery", tot_bm_cm),
        ("D. Keep Bengaluru only, STOP free delivery", tot_ben_cm),
        ("E. Shut down Night Owl completely", 0.0),
    ]
    for name, val in scenarios:
        ann = val * (52.0 / 8.0)
        print(f"  {name:52s}: 8wk = Rs {val:+10,.0f} | annualized = Rs {ann:+11,.0f}")

    # Save CSVs for dashboard
    with open("data/mart/cfo_city_scenarios.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(city_out[0].keys()))
        w.writeheader()
        w.writerows(city_out)

    with open("data/mart/cfo_option_summary.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["option", "cm_8wk_inr", "cm_annualized_inr"])
        for name, val in scenarios:
            w.writerow([name, round(val, 0), round(val * 52.0 / 8.0, 0)])

    print("\nSaved data/mart/cfo_city_scenarios.csv and data/mart/cfo_option_summary.csv")


if __name__ == "__main__":
    main()