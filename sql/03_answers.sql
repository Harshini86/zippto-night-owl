-- Create Gold schema for business-ready tables and final Q1-Q12 metrics
CREATE SCHEMA IF NOT EXISTS gold;

-- 1. Enriched order-level fact table (joins dimensions + hourly rider cost + cost sheet)
CREATE OR REPLACE TABLE gold.fact_orders AS
SELECT
    o.*,
    (LOWER(TRIM(s.night_enabled)) = 'true') AS store_night_enabled,
    CAST(c.signup_date AS DATE) AS signup_date,
    e.experiment_group,
    r.rider_cost_per_order AS rider_cost,
    cs.packaging_cost_per_order AS packaging_cost,
    cs.gross_margin_on_goods AS goods_margin_rate,
    cs.night_store_cost_per_store_per_night_inr AS store_night_fixed_cost,
    CASE
        WHEN o.status = 'DELIVERED' THEN (o.delivered_minutes <= o.promised_minutes)
        ELSE NULL
    END AS is_on_time,
    -- Cost sheet verbatim formula: 22% of (GMV - discount) + delivery fee
    cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee AS net_rev_gross_basis,
    -- Sensitivity A: 22% margin applied to net GMV (after refunds)
    cs.gross_margin_on_goods * (o.net_gmv - o.discount) + o.delivery_fee AS net_rev_after_refund_margin,
    -- Variable contribution margin BEFORE night store fixed cost
    (cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee)
        - r.rider_cost_per_order - cs.packaging_cost_per_order AS cm_var_gross_basis,
    (cs.gross_margin_on_goods * (o.net_gmv - o.discount) + o.delivery_fee)
        - r.rider_cost_per_order - cs.packaging_cost_per_order AS cm_var_net_margin,
    -- Sensitivity B: Zippto absorbs 100% of refund_amount (negative)
    (cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee)
        + o.refund_amount - r.rider_cost_per_order - cs.packaging_cost_per_order AS cm_var_full_refund
FROM silver.orders_clean o
LEFT JOIN bronze.stores_raw s ON o.store_id = s.store_id
LEFT JOIN bronze.customers_raw c ON o.customer_id = c.customer_id
LEFT JOIN bronze.experiment_raw e ON o.customer_id = e.customer_id
LEFT JOIN bronze.cost_rider_raw r ON o.order_hour = r.hour
CROSS JOIN bronze.cost_sheet_raw cs;


-- 2. Complete Store-Night spine (every night-enabled store x all 56 post-launch nights, incl. 0-order nights)
CREATE OR REPLACE TABLE gold.store_night_daily AS
WITH calendar_nights AS (
    SELECT CAST(ts AS DATE) AS night_date
    FROM generate_series(DATE '2026-09-28', DATE '2026-11-22', INTERVAL 1 DAY) AS t(ts)
),
night_stores AS (
    SELECT TRIM(store_id) AS store_id, TRIM(city) AS city
    FROM bronze.stores_raw
    WHERE LOWER(TRIM(night_enabled)) = 'true'
),
spine AS (
    SELECT
        ns.store_id,
        ns.city,
        cn.night_date,
        cs.night_store_cost_per_store_per_night_inr AS fixed_night_cost
    FROM night_stores ns
    CROSS JOIN calendar_nights cn
    CROSS JOIN bronze.cost_sheet_raw cs
),
actuals AS (
    SELECT
        store_id,
        order_date AS night_date,
        COUNT(*) AS delivered_orders,
        SUM(gmv) AS gmv,
        SUM(net_gmv) AS net_gmv,
        SUM(cm_var_gross_basis) AS cm_var_gross_basis,
        SUM(cm_var_net_margin) AS cm_var_net_margin,
        SUM(cm_var_full_refund) AS cm_var_full_refund
    FROM gold.fact_orders
    WHERE status = 'DELIVERED'
      AND launch_period = 'post_launch'
      AND is_night
    GROUP BY store_id, order_date
)
SELECT
    sp.store_id,
    sp.city,
    sp.night_date,
    COALESCE(a.delivered_orders, 0) AS delivered_orders,
    (COALESCE(a.delivered_orders, 0) = 0) AS is_zero_order_night,
    COALESCE(a.gmv, 0.0) AS gmv,
    COALESCE(a.net_gmv, 0.0) AS net_gmv,
    sp.fixed_night_cost,
    COALESCE(a.cm_var_gross_basis, 0.0) - sp.fixed_night_cost AS cm_total_gross_basis,
    COALESCE(a.cm_var_net_margin, 0.0) - sp.fixed_night_cost AS cm_total_net_margin,
    COALESCE(a.cm_var_full_refund, 0.0) - sp.fixed_night_cost AS cm_total_full_refund
FROM spine sp
LEFT JOIN actuals a
  ON sp.store_id = a.store_id AND sp.night_date = a.night_date;


-- QA: Confirm Gold joins created 0 NULLs and no fan-out
SELECT 'fact_orders_rows' AS check_name, COUNT(*) AS val FROM gold.fact_orders
UNION ALL SELECT 'null_rider_cost', COUNT(*) FROM gold.fact_orders WHERE rider_cost IS NULL
UNION ALL SELECT 'null_store_flag', COUNT(*) FROM gold.fact_orders WHERE store_night_enabled IS NULL
UNION ALL SELECT 'null_exp_group', COUNT(*) FROM gold.fact_orders WHERE experiment_group IS NULL
UNION ALL SELECT 'night_enabled_stores', COUNT(*) FROM bronze.stores_raw WHERE LOWER(TRIM(night_enabled)) = 'true'
UNION ALL SELECT 'total_store_nights', COUNT(*) FROM gold.store_night_daily
UNION ALL SELECT 'zero_order_store_nights', COUNT(*) FROM gold.store_night_daily WHERE is_zero_order_night;


-- ============================================================================
-- Q1: Delivered orders after cleaning (all 16 weeks)
-- ============================================================================
SELECT 'Q1_delivered_orders_16wk' AS metric, COUNT(*) AS value
FROM gold.fact_orders
WHERE status = 'DELIVERED';


-- ============================================================================
-- Q2: Net GMV by city since launch (ranked)
-- ============================================================================
SELECT
    RANK() OVER (ORDER BY SUM(net_gmv) DESC) AS rank,
    city,
    COUNT(*) AS delivered_orders,
    ROUND(SUM(gmv), 2) AS gross_gmv,
    ROUND(SUM(refund_amount), 2) AS refunds,
    ROUND(SUM(net_gmv), 2) AS net_gmv
FROM gold.fact_orders
WHERE status = 'DELIVERED' AND launch_period = 'post_launch'
GROUP BY city
ORDER BY net_gmv DESC;


-- ============================================================================
-- Q3, Q4, Q5, Q9: Night vs Day since launch (share, AOV, on-time %, refund rate)
-- ============================================================================
SELECT
    CASE WHEN is_night THEN 'night' ELSE 'day' END AS daypart,
    COUNT(*) AS delivered_orders,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS q3_order_share_pct,
    ROUND(AVG(gmv), 2) AS q4_aov_gmv,
    ROUND(AVG(net_gmv), 2) AS aov_net_gmv,
    ROUND(100.0 * AVG(CASE WHEN is_on_time THEN 1.0 ELSE 0.0 END), 2) AS q5_on_time_pct,
    ROUND(AVG(delivered_minutes), 2) AS avg_deliv_min,
    ROUND(-100.0 * SUM(refund_amount) / SUM(gmv), 2) AS q9_refund_gmv_pct,
    ROUND(100.0 * AVG(CASE WHEN is_refunded THEN 1.0 ELSE 0.0 END), 2) AS refund_order_pct
FROM gold.fact_orders
WHERE status = 'DELIVERED' AND launch_period = 'post_launch'
GROUP BY is_night
ORDER BY is_night DESC;


-- ============================================================================
-- Q6: Contribution margin per order — Night vs Day since launch
-- (shows exact cost_sheet formula + both refund sensitivities!)
-- ============================================================================
WITH order_totals AS (
    SELECT
        is_night,
        COUNT(*) AS orders,
        SUM(net_rev_gross_basis) AS net_rev_gross,
        SUM(rider_cost) AS rider_cost,
        SUM(packaging_cost) AS packaging_cost,
        SUM(cm_var_gross_basis) AS cm_var_gross,
        SUM(cm_var_net_margin) AS cm_var_net_margin,
        SUM(cm_var_full_refund) AS cm_var_full_refund
    FROM gold.fact_orders
    WHERE status = 'DELIVERED' AND launch_period = 'post_launch'
    GROUP BY is_night
),
fixed_night AS (
    SELECT SUM(fixed_night_cost) AS total_fixed_night_cost
    FROM gold.store_night_daily
)
SELECT
    CASE WHEN o.is_night THEN 'night' ELSE 'day' END AS daypart,
    o.orders,
    ROUND(o.net_rev_gross / o.orders, 2) AS net_rev_per_ord,
    ROUND(o.rider_cost / o.orders, 2) AS rider_per_ord,
    ROUND(o.packaging_cost / o.orders, 2) AS pkg_per_ord,
    ROUND(CASE WHEN o.is_night THEN f.total_fixed_night_cost / o.orders ELSE 0.0 END, 2) AS store_fixed_per_ord,
    ROUND((o.cm_var_gross - CASE WHEN o.is_night THEN f.total_fixed_night_cost ELSE 0.0 END) / o.orders, 2) AS q6_cm_gross_formula,
    ROUND((o.cm_var_net_margin - CASE WHEN o.is_night THEN f.total_fixed_night_cost ELSE 0.0 END) / o.orders, 2) AS cm_net_refund_22pct,
    ROUND((o.cm_var_full_refund - CASE WHEN o.is_night THEN f.total_fixed_night_cost ELSE 0.0 END) / o.orders, 2) AS cm_full_refund_hit
FROM order_totals o
CROSS JOIN fixed_night f
ORDER BY o.is_night DESC;


-- ============================================================================
-- Q7: Contribution margin per NIGHT order by city (most negative first)
-- ============================================================================
WITH city_orders AS (
    SELECT
        city,
        COUNT(*) AS night_orders,
        SUM(cm_var_gross_basis) AS cm_var_gross,
        SUM(cm_var_net_margin) AS cm_var_net_margin,
        SUM(cm_var_full_refund) AS cm_var_full_refund,
        ROUND(AVG(gmv), 2) AS avg_night_gmv
    FROM gold.fact_orders
    WHERE status = 'DELIVERED' AND launch_period = 'post_launch' AND is_night
    GROUP BY city
),
city_fixed AS (
    SELECT
        city,
        COUNT(DISTINCT store_id) AS night_stores,
        COUNT(*) AS store_nights,
        SUM(CASE WHEN is_zero_order_night THEN 1 ELSE 0 END) AS zero_order_nights,
        SUM(fixed_night_cost) AS fixed_night_cost
    FROM gold.store_night_daily
    GROUP BY city
)
SELECT
    c.city,
    f.night_stores,
    f.zero_order_nights,
    c.night_orders,
    c.avg_night_gmv,
    ROUND((c.cm_var_gross - f.fixed_night_cost) / c.night_orders, 2) AS q7_cm_gross_per_ord,
    ROUND((c.cm_var_net_margin - f.fixed_night_cost) / c.night_orders, 2) AS cm_net22_per_ord,
    ROUND((c.cm_var_full_refund - f.fixed_night_cost) / c.night_orders, 2) AS cm_full_ref_per_ord,
    ROUND(c.cm_var_gross - f.fixed_night_cost, 0) AS total_night_cm_inr
FROM city_orders c
JOIN city_fixed f ON c.city = f.city
ORDER BY q7_cm_gross_per_ord ASC;


-- ============================================================================
-- Q8: Night repeat rate (% of night customers with >= 2 night orders since launch)
-- ============================================================================
WITH cust_night AS (
    SELECT customer_id, COUNT(*) AS night_orders
    FROM gold.fact_orders
    WHERE status = 'DELIVERED' AND launch_period = 'post_launch' AND is_night
    GROUP BY customer_id
)
SELECT
    COUNT(*) AS night_customers,
    COUNT(*) FILTER (WHERE night_orders >= 2) AS repeat_customers,
    ROUND(100.0 * COUNT(*) FILTER (WHERE night_orders >= 2) / COUNT(*), 2) AS q8_night_repeat_pct
FROM cust_night;


-- ============================================================================
-- Q10 & Q11: Data quality answers (from Bronze / Silver reconciliation)
-- ============================================================================
SELECT 'Q10_dups_removed_raw' AS metric,
       (SELECT COUNT(*) FROM bronze.orders_raw) - (SELECT COUNT(*) FROM silver.stg_orders_dedup) AS value
UNION ALL
SELECT 'Q10_dups_non_test',
       (SELECT COUNT(*) FROM bronze.orders_raw WHERE LOWER(TRIM(is_test)) = 'false')
       - (SELECT COUNT(*) FROM silver.stg_orders_dedup WHERE NOT is_test)
UNION ALL
SELECT 'Q10_dups_delivered_non_test',
       (SELECT COUNT(*) FROM bronze.orders_raw WHERE LOWER(TRIM(is_test)) = 'false' AND UPPER(TRIM(status)) = 'DELIVERED')
       - (SELECT COUNT(*) FROM silver.orders_clean WHERE status = 'DELIVERED')
UNION ALL
SELECT 'Q11_raw_utc_rows',
       (SELECT COUNT(*) FROM bronze.orders_raw WHERE created_at LIKE '%Z');


-- ============================================================================
-- Q12: Experiment — night orders per assigned user & % lift
-- (also checks average delivery fee to confirm treatment actually fired!)
-- ============================================================================
WITH assigned AS (
    SELECT TRIM(customer_id) AS customer_id, TRIM(experiment_group) AS experiment_group
    FROM bronze.experiment_raw
),
cust_night AS (
    SELECT
        customer_id,
        COUNT(*) AS night_orders,
        SUM(delivery_fee) AS night_delivery_fee,
        SUM(cm_var_gross_basis) AS night_cm_var
    FROM gold.fact_orders
    WHERE status = 'DELIVERED' AND launch_period = 'post_launch' AND is_night
    GROUP BY customer_id
),
by_group AS (
    SELECT
        a.experiment_group,
        COUNT(*) AS assigned_users,
        COUNT(*) FILTER (WHERE COALESCE(cn.night_orders, 0) > 0) AS night_buyers,
        SUM(COALESCE(cn.night_orders, 0)) AS night_orders,
        ROUND(AVG(COALESCE(cn.night_orders, 0.0)), 6) AS night_orders_per_user,
        ROUND(SUM(COALESCE(cn.night_delivery_fee, 0.0)) / NULLIF(SUM(COALESCE(cn.night_orders, 0)), 0), 2) AS avg_night_deliv_fee,
        ROUND(AVG(COALESCE(cn.night_cm_var, 0.0)), 2) AS var_cm_per_user
    FROM assigned a
    LEFT JOIN cust_night cn ON a.customer_id = cn.customer_id
    GROUP BY a.experiment_group
)
SELECT
    *,
    ROUND(100.0 * (night_orders_per_user / MAX(CASE WHEN experiment_group = 'control' THEN night_orders_per_user END) OVER () - 1.0), 2) AS q12_pct_lift_vs_control
FROM by_group
ORDER BY experiment_group;