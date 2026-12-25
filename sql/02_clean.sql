-- Create Silver schema for cleaned, typed, deduplicated data
CREATE SCHEMA IF NOT EXISTS silver;

-- Step 1: Standardize formats FIRST, then deduplicate to 1 row per order_id
CREATE OR REPLACE TABLE silver.stg_orders_dedup AS
WITH standardized AS (
    SELECT
        TRIM(order_id) AS order_id,
        TRIM(customer_id) AS customer_id,
        TRIM(store_id) AS store_id,
        TRIM(rider_id) AS rider_id,
        CASE
            WHEN LOWER(TRIM(city)) IN ('bengaluru', 'bangalore', 'blr') THEN 'Bengaluru'
            WHEN LOWER(TRIM(city)) IN ('mumbai', 'bombay') THEN 'Mumbai'
            WHEN LOWER(TRIM(city)) IN ('gurugram', 'gurgaon') THEN 'Gurugram'
            WHEN LOWER(TRIM(city)) IN ('hyderabad', 'hyd') THEN 'Hyderabad'
            ELSE TRIM(city)
        END AS city,
        CASE
            WHEN created_at LIKE '%Z'
                THEN CAST(REPLACE(REPLACE(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP)
                     + INTERVAL '5 hours 30 minutes'
            ELSE CAST(created_at AS TIMESTAMP)
        END AS created_ist,
        source_system,
        UPPER(TRIM(status)) AS status,
        CAST(gmv AS DOUBLE) AS gmv,
        TRY_CAST(discount AS DOUBLE) AS discount,
        TRY_CAST(delivery_fee AS DOUBLE) AS delivery_fee,
        NULLIF(TRIM(promo_code), '') AS promo_code,
        TRY_CAST(promised_minutes AS INT) AS promised_minutes,
        TRY_CAST(delivered_minutes AS DOUBLE) AS delivered_minutes,
        (LOWER(TRIM(is_test)) = 'true') AS is_test
    FROM bronze.orders_raw
),
ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY order_id
            ORDER BY CASE WHEN source_system = 'app' THEN 1 ELSE 2 END
        ) AS rn
    FROM standardized
)
SELECT * EXCLUDE (rn)
FROM ranked
WHERE rn = 1;


-- Verify: 0 duplicates left, check NULLs on TRY_CAST columns, and inspect refund discount/fee
SELECT
    status,
    is_test,
    COUNT(*) AS rows,
    COUNT(*) - COUNT(DISTINCT order_id) AS dup_left,
    COUNT(*) FILTER (WHERE discount IS NULL) AS null_disc,
    COUNT(*) FILTER (WHERE delivery_fee IS NULL) AS null_fee,
    COUNT(*) FILTER (WHERE promised_minutes IS NULL) AS null_prom,
    ROUND(SUM(gmv), 2) AS sum_gmv,
    ROUND(SUM(discount), 2) AS sum_disc,
    ROUND(SUM(delivery_fee), 2) AS sum_fee
FROM silver.stg_orders_dedup
GROUP BY ALL
ORDER BY rows DESC;



-- Step 2: Separate clean non-test refund events (linked to parent_order_id)
CREATE OR REPLACE TABLE silver.refunds AS
SELECT
    order_id AS refund_order_id,
    REGEXP_REPLACE(order_id, '-R$', '') AS parent_order_id,
    created_ist AS refunded_at_ist,
    gmv AS refund_amount
FROM silver.stg_orders_dedup
WHERE status = 'REFUNDED'
  AND NOT is_test;


-- Step 3: Build final Silver orders table (1 row per real placed order; refunds attached to PARENT clock)
CREATE OR REPLACE TABLE silver.orders_clean AS
WITH refund_agg AS (
    SELECT
        parent_order_id,
        COUNT(*) AS refund_row_cnt,
        SUM(refund_amount) AS refund_amount,
        MAX(refunded_at_ist) AS refunded_at_ist
    FROM silver.refunds
    GROUP BY parent_order_id
)
SELECT
    o.order_id,
    o.customer_id,
    o.store_id,
    o.rider_id,
    o.city,
    o.created_ist,
    CAST(o.created_ist AS DATE) AS order_date,
    HOUR(o.created_ist) AS order_hour,
    (HOUR(o.created_ist) < 4) AS is_night,
    CASE
        WHEN o.created_ist >= TIMESTAMP '2026-09-28 00:00:00' THEN 'post_launch'
        ELSE 'pre_launch'
    END AS launch_period,
    o.source_system,
    o.status,
    o.gmv,
    o.discount,
    o.delivery_fee,
    o.promo_code,
    o.promised_minutes,
    o.delivered_minutes,
    CASE
        WHEN o.status = 'DELIVERED' THEN (o.delivered_minutes > o.promised_minutes)
        ELSE NULL
    END AS is_late,
    (r.parent_order_id IS NOT NULL) AS is_refunded,
    COALESCE(r.refund_amount, 0.0) AS refund_amount,
    r.refunded_at_ist,
    CASE
        WHEN o.status = 'DELIVERED' THEN o.gmv + COALESCE(r.refund_amount, 0.0)
        ELSE 0.0
    END AS net_gmv
FROM silver.stg_orders_dedup o
LEFT JOIN refund_agg r ON o.order_id = r.parent_order_id
WHERE o.status != 'REFUNDED'
  AND NOT o.is_test;


-- QA Check A: Row reconciliation (Bronze -> Dedup -> Silver)
SELECT 'bronze_raw_rows'        AS check_name, COUNT(*) AS val FROM bronze.orders_raw
UNION ALL SELECT 'stg_dedup_rows',             COUNT(*) FROM silver.stg_orders_dedup
UNION ALL SELECT 'dups_removed',               (SELECT COUNT(*) FROM bronze.orders_raw) - (SELECT COUNT(*) FROM silver.stg_orders_dedup)
UNION ALL SELECT 'test_orders_removed',        COUNT(*) FROM silver.stg_orders_dedup WHERE is_test
UNION ALL SELECT 'silver_orders_clean',        COUNT(*) FROM silver.orders_clean
UNION ALL SELECT 'silver_delivered',           COUNT(*) FROM silver.orders_clean WHERE status = 'DELIVERED'
UNION ALL SELECT 'silver_cancelled',           COUNT(*) FROM silver.orders_clean WHERE status = 'CANCELLED'
UNION ALL SELECT 'silver_refunds_table',       COUNT(*) FROM silver.refunds
UNION ALL SELECT 'orders_marked_refunded',     COUNT(*) FROM silver.orders_clean WHERE is_refunded
UNION ALL SELECT 'unmatched_refunds',          (SELECT COUNT(*) FROM silver.refunds) - (SELECT COUNT(*) FROM silver.orders_clean WHERE is_refunded)
UNION ALL SELECT 'dup_silver_order_ids',       COUNT(*) - COUNT(DISTINCT order_id) FROM silver.orders_clean
UNION ALL SELECT 'null_delivered_min_deliv',   COUNT(*) FROM silver.orders_clean WHERE status = 'DELIVERED' AND delivered_minutes IS NULL;


-- QA Check B: Money reconciliation (must match down to the paisa)
SELECT
    ROUND(SUM(gmv) FILTER (WHERE status = 'DELIVERED'), 2) AS gross_delivered_gmv,
    ROUND(SUM(refund_amount), 2) AS total_refunds,
    ROUND(SUM(net_gmv), 2) AS net_delivered_gmv,
    ROUND(SUM(discount) FILTER (WHERE status = 'DELIVERED'), 2) AS delivered_discount,
    ROUND(SUM(delivery_fee) FILTER (WHERE status = 'DELIVERED'), 2) AS delivered_fee
FROM silver.orders_clean;