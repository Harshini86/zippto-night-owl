-- ============================================================================
-- 1. EXPORT CLEAN DATA MARTS (ready for tomorrow's dashboard & Python stats)
-- ============================================================================
COPY (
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
    ORDER BY net_gmv DESC
) TO 'data/mart/q2_city_net_gmv.csv' (HEADER, DELIMITER ',');

COPY (
    SELECT
        CASE WHEN is_night THEN 'night' ELSE 'day' END AS daypart,
        COUNT(*) AS delivered_orders,
        ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS q3_order_share_pct,
        ROUND(AVG(gmv), 2) AS q4_aov_gmv,
        ROUND(AVG(net_gmv), 2) AS aov_net_gmv,
        ROUND(AVG(discount), 2) AS avg_discount,
        ROUND(AVG(delivery_fee), 2) AS avg_delivery_fee,
        ROUND(100.0 * AVG(CASE WHEN is_on_time THEN 1.0 ELSE 0.0 END), 2) AS q5_on_time_pct,
        ROUND(AVG(delivered_minutes), 2) AS avg_deliv_min,
        ROUND(AVG(promised_minutes), 2) AS avg_promised_min,
        ROUND(-100.0 * SUM(refund_amount) / SUM(gmv), 2) AS q9_refund_gmv_pct,
        ROUND(100.0 * AVG(CASE WHEN is_refunded THEN 1.0 ELSE 0.0 END), 2) AS refund_order_pct
    FROM gold.fact_orders
    WHERE status = 'DELIVERED' AND launch_period = 'post_launch'
    GROUP BY is_night
    ORDER BY is_night DESC
) TO 'data/mart/q3_q4_q5_q9_daypart.csv' (HEADER, DELIMITER ',');

COPY (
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
        SELECT SUM(fixed_night_cost) AS total_fixed_night_cost FROM gold.store_night_daily
    )
    SELECT
        CASE WHEN o.is_night THEN 'night' ELSE 'day' END AS daypart,
        o.orders,
        ROUND(o.net_rev_gross / o.orders, 2) AS net_rev_per_ord,
        ROUND(o.rider_cost / o.orders, 2) AS rider_per_ord,
        ROUND(o.packaging_cost / o.orders, 2) AS pkg_per_ord,
        ROUND(CASE WHEN o.is_night THEN f.total_fixed_night_cost / o.orders ELSE 0.0 END, 2) AS store_fixed_per_ord,
        ROUND(o.cm_var_gross / o.orders, 2) AS var_cm_per_ord,
        ROUND((o.cm_var_gross - CASE WHEN o.is_night THEN f.total_fixed_night_cost ELSE 0.0 END) / o.orders, 2) AS q6_cm_gross_formula,
        ROUND((o.cm_var_net_margin - CASE WHEN o.is_night THEN f.total_fixed_night_cost ELSE 0.0 END) / o.orders, 2) AS cm_net_refund_22pct,
        ROUND((o.cm_var_full_refund - CASE WHEN o.is_night THEN f.total_fixed_night_cost ELSE 0.0 END) / o.orders, 2) AS cm_full_refund_hit
    FROM order_totals o CROSS JOIN fixed_night f
    ORDER BY o.is_night DESC
) TO 'data/mart/q6_unit_economics.csv' (HEADER, DELIMITER ',');

COPY (
    WITH city_orders AS (
        SELECT
            city,
            COUNT(*) AS night_orders,
            ROUND(AVG(gmv), 2) AS avg_night_gmv,
            ROUND(AVG(delivery_fee), 2) AS avg_fee,
            ROUND(AVG(discount), 2) AS avg_disc,
            ROUND(100.0 * AVG(CASE WHEN is_on_time THEN 1.0 ELSE 0.0 END), 2) AS on_time_pct,
            ROUND(-100.0 * SUM(refund_amount) / SUM(gmv), 2) AS refund_gmv_pct,
            SUM(cm_var_gross_basis) AS cm_var_gross,
            SUM(cm_var_net_margin) AS cm_var_net_margin,
            SUM(cm_var_full_refund) AS cm_var_full_refund
        FROM gold.fact_orders
        WHERE status = 'DELIVERED' AND launch_period = 'post_launch' AND is_night
        GROUP BY city
    ),
    city_fixed AS (
        SELECT
            city,
            COUNT(DISTINCT store_id) AS night_stores,
            COUNT(*) AS store_nights,
            SUM(fixed_night_cost) AS fixed_night_cost
        FROM gold.store_night_daily
        GROUP BY city
    )
    SELECT
        c.city,
        f.night_stores,
        c.night_orders,
        ROUND(c.night_orders * 1.0 / f.store_nights, 2) AS orders_per_store_night,
        c.avg_night_gmv,
        c.avg_fee,
        c.avg_disc,
        c.on_time_pct,
        c.refund_gmv_pct,
        ROUND(c.cm_var_gross / c.night_orders, 2) AS var_cm_per_ord,
        ROUND(f.fixed_night_cost / c.night_orders, 2) AS fixed_per_ord,
        ROUND((c.cm_var_gross - f.fixed_night_cost) / c.night_orders, 2) AS q7_cm_gross_per_ord,
        ROUND((c.cm_var_net_margin - f.fixed_night_cost) / c.night_orders, 2) AS cm_net22_per_ord,
        ROUND((c.cm_var_full_refund - f.fixed_night_cost) / c.night_orders, 2) AS cm_full_ref_per_ord,
        ROUND(c.cm_var_gross - f.fixed_night_cost, 0) AS total_night_cm_inr
    FROM city_orders c JOIN city_fixed f ON c.city = f.city
    ORDER BY q7_cm_gross_per_ord ASC
) TO 'data/mart/q7_city_night_economics.csv' (HEADER, DELIMITER ',');

COPY (
    WITH assigned AS (
        SELECT TRIM(customer_id) AS customer_id, TRIM(experiment_group) AS experiment_group
        FROM bronze.experiment_raw
    ),
    cust_agg AS (
        SELECT
            customer_id,
            COUNT(*) FILTER (WHERE is_night) AS night_orders,
            SUM(gmv) FILTER (WHERE is_night) AS night_gmv,
            SUM(delivery_fee) FILTER (WHERE is_night) AS night_deliv_fee,
            SUM(discount) FILTER (WHERE is_night) AS night_disc,
            SUM(refund_amount) FILTER (WHERE is_night) AS night_refunds,
            SUM(cm_var_gross_basis) FILTER (WHERE is_night) AS night_cm_var,
            COUNT(*) FILTER (WHERE NOT is_night) AS day_orders,
            SUM(delivery_fee) FILTER (WHERE NOT is_night) AS day_deliv_fee
        FROM gold.fact_orders
        WHERE status = 'DELIVERED' AND launch_period = 'post_launch'
        GROUP BY customer_id
    )
    SELECT
        a.customer_id,
        a.experiment_group,
        COALESCE(c.night_orders, 0) AS night_orders,
        COALESCE(c.night_gmv, 0.0) AS night_gmv,
        COALESCE(c.night_deliv_fee, 0.0) AS night_deliv_fee,
        COALESCE(c.night_disc, 0.0) AS night_disc,
        COALESCE(c.night_refunds, 0.0) AS night_refunds,
        COALESCE(c.night_cm_var, 0.0) AS night_cm_var,
        COALESCE(c.day_orders, 0) AS day_orders,
        COALESCE(c.day_deliv_fee, 0.0) AS day_deliv_fee
    FROM assigned a
    LEFT JOIN cust_agg c ON a.customer_id = c.customer_id
) TO 'data/mart/exp_user_level.csv' (HEADER, DELIMITER ',');

COPY (
    SELECT
        CAST(FLOOR(DATEDIFF('day', DATE '2026-08-03', order_date) / 7.0) AS INT) + 1 AS week_num,
        MIN(order_date) AS week_start,
        launch_period,
        CASE WHEN is_night THEN 'night' ELSE 'day' END AS daypart,
        COUNT(*) AS delivered_orders,
        ROUND(SUM(net_gmv), 2) AS net_gmv,
        ROUND(AVG(gmv), 2) AS aov_gmv,
        ROUND(100.0 * AVG(CASE WHEN is_on_time THEN 1.0 ELSE 0.0 END), 2) AS on_time_pct,
        ROUND(-100.0 * SUM(refund_amount) / SUM(gmv), 2) AS refund_gmv_pct,
        ROUND(SUM(cm_var_gross_basis), 2) AS cm_var_gross
    FROM gold.fact_orders
    WHERE status = 'DELIVERED'
    GROUP BY week_num, launch_period, is_night
    ORDER BY week_num, is_night DESC
) TO 'data/mart/weekly_trends.csv' (HEADER, DELIMITER ',');

COPY (
    SELECT
        order_hour,
        COUNT(*) AS delivered_orders,
        ROUND(AVG(gmv), 2) AS aov_gmv,
        ROUND(AVG(rider_cost), 2) AS rider_cost,
        ROUND(100.0 * AVG(CASE WHEN is_on_time THEN 1.0 ELSE 0.0 END), 2) AS on_time_pct,
        ROUND(-100.0 * SUM(refund_amount) / SUM(gmv), 2) AS refund_gmv_pct,
        ROUND(AVG(cm_var_gross_basis), 2) AS var_cm_per_ord
    FROM gold.fact_orders
    WHERE status = 'DELIVERED' AND launch_period = 'post_launch'
    GROUP BY order_hour
    ORDER BY order_hour
) TO 'data/mart/hourly_post_launch.csv' (HEADER, DELIMITER ',');

COPY (
    SELECT
        store_id,
        city,
        COUNT(*) AS store_nights,
        SUM(delivered_orders) AS night_orders,
        ROUND(SUM(delivered_orders) * 1.0 / COUNT(*), 2) AS orders_per_night,
        ROUND(SUM(net_gmv), 2) AS net_gmv,
        ROUND(SUM(fixed_night_cost), 2) AS fixed_cost,
        ROUND(SUM(cm_total_gross_basis), 2) AS total_cm_gross,
        ROUND(SUM(cm_total_gross_basis) / NULLIF(SUM(delivered_orders), 0), 2) AS cm_per_night_ord
    FROM gold.store_night_daily
    GROUP BY store_id, city
    ORDER BY total_cm_gross ASC
) TO 'data/mart/store_night_summary.csv' (HEADER, DELIMITER ',');