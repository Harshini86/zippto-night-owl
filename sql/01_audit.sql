-- Create the Bronze schema to keep raw source data untouched
CREATE SCHEMA IF NOT EXISTS bronze;

-- Load raw CSVs as pure text (all_varchar=true)
CREATE OR REPLACE TABLE bronze.orders_raw AS
SELECT * FROM read_csv('data/raw/orders.csv', all_varchar=true, header=true);

CREATE OR REPLACE TABLE bronze.customers_raw AS
SELECT * FROM read_csv('data/raw/customers.csv', all_varchar=true, header=true);

CREATE OR REPLACE TABLE bronze.stores_raw AS
SELECT * FROM read_csv('data/raw/stores.csv', all_varchar=true, header=true);

CREATE OR REPLACE TABLE bronze.riders_raw AS
SELECT * FROM read_csv('data/raw/riders.csv', all_varchar=true, header=true);

CREATE OR REPLACE TABLE bronze.experiment_raw AS
SELECT * FROM read_csv('data/raw/experiment_assignment.csv', all_varchar=true, header=true);

-- Tiny clean reference files (safe for DuckDB to auto-detect numbers)
CREATE OR REPLACE TABLE bronze.cost_rider_raw AS
SELECT * FROM read_csv('data/raw/cost_rider_by_hour.csv', header=true);

CREATE OR REPLACE TABLE bronze.cost_sheet_raw AS
SELECT * FROM read_json_auto('data/raw/cost_sheet.json');


-- CHECK 1: Total rows vs unique primary keys across all main tables
SELECT 'orders_raw' AS table_name,
       COUNT(*) AS total_rows,
       COUNT(DISTINCT order_id) AS unique_keys,
       COUNT(*) - COUNT(DISTINCT order_id) AS duplicate_key_rows
FROM bronze.orders_raw
UNION ALL
SELECT 'customers_raw', COUNT(*), COUNT(DISTINCT customer_id), COUNT(*) - COUNT(DISTINCT customer_id)
FROM bronze.customers_raw
UNION ALL
SELECT 'experiment_raw', COUNT(*), COUNT(DISTINCT customer_id), COUNT(*) - COUNT(DISTINCT customer_id)
FROM bronze.experiment_raw
UNION ALL
SELECT 'stores_raw', COUNT(*), COUNT(DISTINCT store_id), COUNT(*) - COUNT(DISTINCT store_id)
FROM bronze.stores_raw
UNION ALL
SELECT 'riders_raw', COUNT(*), COUNT(DISTINCT rider_id), COUNT(*) - COUNT(DISTINCT rider_id)
FROM bronze.riders_raw;


-- CHECK 2: Are duplicate order_ids exact copies, or conflicting records?
WITH full_dedup AS (
    SELECT DISTINCT * FROM bronze.orders_raw
),
id_counts AS (
    SELECT order_id,
           COUNT(*) AS cnt,
           COUNT(DISTINCT gmv) AS gmv_versions,
           COUNT(DISTINCT status) AS status_versions,
           COUNT(DISTINCT created_at) AS ts_versions
    FROM bronze.orders_raw
    GROUP BY order_id
    HAVING COUNT(*) > 1
)
SELECT
    (SELECT COUNT(*) FROM bronze.orders_raw) AS raw_rows,
    (SELECT COUNT(*) FROM full_dedup) AS distinct_full_rows,
    (SELECT COUNT(*) FROM bronze.orders_raw) - (SELECT COUNT(*) FROM full_dedup) AS exact_duplicate_rows,
    (SELECT COUNT(*) FROM id_counts) AS duplicate_order_ids,
    COALESCE((SELECT SUM(cnt - 1) FROM id_counts), 0) AS extra_order_id_rows,
    (SELECT COUNT(*) FROM id_counts
     WHERE gmv_versions > 1 OR status_versions > 1 OR ts_versions > 1) AS conflicting_duplicate_ids,
    (SELECT COUNT(*) FROM bronze.orders_raw WHERE order_id IS NULL) AS null_order_ids;


-- CHECK 2B: Which columns disagree inside duplicate order_ids?
WITH dup_ids AS (
    SELECT order_id
    FROM bronze.orders_raw
    GROUP BY order_id
    HAVING COUNT(*) > 1
),
per_id AS (
    SELECT
        o.order_id,
        COUNT(DISTINCT COALESCE(o.customer_id, '<NULL>'))       > 1 AS diff_customer,
        COUNT(DISTINCT COALESCE(o.store_id, '<NULL>'))          > 1 AS diff_store,
        COUNT(DISTINCT COALESCE(o.rider_id, '<NULL>'))          > 1 AS diff_rider,
        COUNT(DISTINCT COALESCE(o.city, '<NULL>'))              > 1 AS diff_city,
        COUNT(DISTINCT COALESCE(o.created_at, '<NULL>'))        > 1 AS diff_ts,
        COUNT(DISTINCT COALESCE(o.source_system, '<NULL>'))     > 1 AS diff_src,
        COUNT(DISTINCT COALESCE(o.status, '<NULL>'))            > 1 AS diff_status,
        COUNT(DISTINCT COALESCE(o.gmv, '<NULL>'))               > 1 AS diff_gmv,
        COUNT(DISTINCT COALESCE(o.discount, '<NULL>'))          > 1 AS diff_discount,
        COUNT(DISTINCT COALESCE(o.delivery_fee, '<NULL>'))      > 1 AS diff_fee,
        COUNT(DISTINCT COALESCE(o.promo_code, '<NULL>'))        > 1 AS diff_promo,
        COUNT(DISTINCT COALESCE(o.promised_minutes, '<NULL>'))  > 1 AS diff_promised,
        COUNT(DISTINCT COALESCE(o.delivered_minutes, '<NULL>')) > 1 AS diff_deliv_min,
        COUNT(DISTINCT COALESCE(o.is_test, '<NULL>'))           > 1 AS diff_test
    FROM bronze.orders_raw o
    JOIN dup_ids d ON o.order_id = d.order_id
    GROUP BY o.order_id
)
SELECT 'total_dup_order_ids' AS check_item, COUNT(*) AS order_ids FROM per_id
UNION ALL SELECT 'diff_customer',  COUNT(*) FILTER (WHERE diff_customer)  FROM per_id
UNION ALL SELECT 'diff_store',     COUNT(*) FILTER (WHERE diff_store)     FROM per_id
UNION ALL SELECT 'diff_rider',     COUNT(*) FILTER (WHERE diff_rider)     FROM per_id
UNION ALL SELECT 'diff_city',      COUNT(*) FILTER (WHERE diff_city)      FROM per_id
UNION ALL SELECT 'diff_ts',        COUNT(*) FILTER (WHERE diff_ts)        FROM per_id
UNION ALL SELECT 'diff_src',       COUNT(*) FILTER (WHERE diff_src)       FROM per_id
UNION ALL SELECT 'diff_status',    COUNT(*) FILTER (WHERE diff_status)    FROM per_id
UNION ALL SELECT 'diff_gmv',       COUNT(*) FILTER (WHERE diff_gmv)       FROM per_id
UNION ALL SELECT 'diff_discount',  COUNT(*) FILTER (WHERE diff_discount)  FROM per_id
UNION ALL SELECT 'diff_fee',       COUNT(*) FILTER (WHERE diff_fee)       FROM per_id
UNION ALL SELECT 'diff_promo',     COUNT(*) FILTER (WHERE diff_promo)     FROM per_id
UNION ALL SELECT 'diff_promised',  COUNT(*) FILTER (WHERE diff_promised)  FROM per_id
UNION ALL SELECT 'diff_deliv_min', COUNT(*) FILTER (WHERE diff_deliv_min) FROM per_id
UNION ALL SELECT 'diff_test',      COUNT(*) FILTER (WHERE diff_test)      FROM per_id;


-- CHECK 2C: Print 5 real conflicting order_ids so we can see the difference
SELECT order_id, city, created_at, source_system, status, gmv, delivered_minutes, is_test
FROM bronze.orders_raw
WHERE order_id IN (
    SELECT order_id
    FROM bronze.orders_raw
    GROUP BY order_id
    HAVING COUNT(DISTINCT gmv) > 1
        OR COUNT(DISTINCT status) > 1
        OR COUNT(DISTINCT created_at) > 1
    LIMIT 5
)
ORDER BY order_id;



-- CHECK 2D: Verify whether ALL 1,547 timestamp-differing pairs match once shifted to IST
WITH normalized AS (
    SELECT
        order_id,
        CASE
            WHEN created_at LIKE '%Z'
                THEN TRY_CAST(REPLACE(REPLACE(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP)
                     + INTERVAL '5 hours 30 minutes'
            ELSE TRY_CAST(created_at AS TIMESTAMP)
        END AS created_ist
    FROM bronze.orders_raw
    WHERE order_id IN (
        SELECT order_id FROM bronze.orders_raw GROUP BY order_id HAVING COUNT(*) > 1
    )
)
SELECT
    COUNT(*) AS total_dup_order_ids,
    COUNT(*) FILTER (WHERE ts_versions > 1) AS still_diff_after_ist_fix
FROM (
    SELECT order_id, COUNT(DISTINCT created_ist) AS ts_versions
    FROM normalized
    GROUP BY order_id
);


-- CHECK 3: UTC vs IST timestamp patterns (raw table, BEFORE dedup — feeds Q11!)
SELECT
    source_system,
    (created_at LIKE '%Z') AS ends_with_z,
    (created_at LIKE '%T%') AS has_t_sep,
    COUNT(*) AS row_cnt,
    COUNT(*) FILTER (WHERE
        CASE
            WHEN created_at LIKE '%Z'
                THEN TRY_CAST(REPLACE(REPLACE(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP)
            ELSE TRY_CAST(created_at AS TIMESTAMP)
        END IS NULL
    ) AS bad_ts_cnt,
    MIN(created_at) AS min_ts,
    MAX(created_at) AS max_ts
FROM bronze.orders_raw
GROUP BY ALL
ORDER BY row_cnt DESC;


-- CHECK 4: Raw city spellings (wrapped in |...| so trailing spaces show up)
SELECT '|' || COALESCE(city, '<NULL>') || '|' AS raw_city,
       COUNT(*) AS row_cnt
FROM bronze.orders_raw
GROUP BY raw_city
ORDER BY row_cnt DESC;


-- CHECK 5: Status, refund (-R) suffix, GMV range, and raw is_test values
SELECT
    status,
    (order_id LIKE '%-R') AS has_r_suffix,
    '|' || COALESCE(is_test, '<NULL>') || '|' AS raw_is_test,
    COUNT(*) AS row_cnt,
    MIN(TRY_CAST(gmv AS DOUBLE)) AS min_gmv,
    MAX(TRY_CAST(gmv AS DOUBLE)) AS max_gmv,
    COUNT(*) FILTER (WHERE TRY_CAST(gmv AS DOUBLE) IS NULL) AS bad_gmv
FROM bronze.orders_raw
GROUP BY ALL
ORDER BY row_cnt DESC;



-- CHECK 6: Duplicates broken down by status & is_test
SELECT
    status,
    is_test,
    COUNT(*) AS raw_rows,
    COUNT(DISTINCT order_id) AS unique_order_ids,
    COUNT(*) - COUNT(DISTINCT order_id) AS dup_rows
FROM bronze.orders_raw
GROUP BY ALL
ORDER BY raw_rows DESC;


-- CHECK 7: How do -R refund rows link to their parent order?
WITH parents AS (
    SELECT DISTINCT
        order_id,
        status,
        TRY_CAST(gmv AS DOUBLE) AS parent_gmv,
        CASE
            WHEN created_at LIKE '%Z'
                THEN CAST(REPLACE(REPLACE(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP)
                     + INTERVAL '5 hours 30 minutes'
            ELSE CAST(created_at AS TIMESTAMP)
        END AS parent_ist
    FROM bronze.orders_raw
    WHERE status != 'REFUNDED'
),
refunds AS (
    SELECT DISTINCT
        order_id,
        REGEXP_REPLACE(order_id, '-R$', '') AS parent_id,
        TRY_CAST(gmv AS DOUBLE) AS refund_gmv,
        CASE
            WHEN created_at LIKE '%Z'
                THEN CAST(REPLACE(REPLACE(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP)
                     + INTERVAL '5 hours 30 minutes'
            ELSE CAST(created_at AS TIMESTAMP)
        END AS refund_ist
    FROM bronze.orders_raw
    WHERE status = 'REFUNDED'
)
SELECT
    COUNT(*) AS unique_refunds,
    COUNT(*) FILTER (WHERE p.order_id IS NOT NULL) AS matched_parent,
    COUNT(*) FILTER (WHERE p.order_id IS NULL) AS orphan_refunds,
    COUNT(*) FILTER (WHERE p.status = 'DELIVERED') AS parent_delivered,
    COUNT(*) FILTER (WHERE p.status = 'CANCELLED') AS parent_cancelled,
    COUNT(*) FILTER (WHERE ABS(r.refund_gmv + p.parent_gmv) < 0.02) AS full_refunds,
    COUNT(*) FILTER (WHERE r.refund_ist != p.parent_ist) AS diff_ts_from_parent,
    COUNT(*) FILTER (WHERE r.refund_ist < TIMESTAMP '2026-09-28 00:00:00'
                     AND p.parent_ist < TIMESTAMP '2026-09-28 00:00:00') AS both_pre_launch,
    COUNT(*) FILTER (WHERE (HOUR(r.refund_ist) < 4) != (HOUR(p.parent_ist) < 4)) AS flips_night_day
FROM refunds r
LEFT JOIN parents p ON r.parent_id = p.order_id;


-- CHECK 8: Orphan foreign keys & standardized city vs stores.csv
WITH cleaned_city AS (
    SELECT DISTINCT
        order_id, customer_id, store_id, rider_id,
        CASE
            WHEN LOWER(TRIM(city)) IN ('bengaluru', 'bangalore', 'blr') THEN 'Bengaluru'
            WHEN LOWER(TRIM(city)) IN ('mumbai', 'bombay') THEN 'Mumbai'
            WHEN LOWER(TRIM(city)) IN ('gurugram', 'gurgaon') THEN 'Gurugram'
            WHEN LOWER(TRIM(city)) IN ('hyderabad', 'hyd') THEN 'Hyderabad'
            ELSE city
        END AS std_city
    FROM bronze.orders_raw
)
SELECT
    COUNT(*) FILTER (WHERE c.customer_id IS NULL) AS missing_customer,
    COUNT(*) FILTER (WHERE s.store_id IS NULL) AS missing_store,
    COUNT(*) FILTER (WHERE r.rider_id IS NULL) AS missing_rider,
    COUNT(*) FILTER (WHERE e.customer_id IS NULL) AS missing_exp_user,
    COUNT(*) FILTER (WHERE o.std_city != s.city) AS city_mismatch_vs_store
FROM cleaned_city o
LEFT JOIN bronze.customers_raw c ON o.customer_id = c.customer_id
LEFT JOIN bronze.stores_raw s ON o.store_id = s.store_id
LEFT JOIN bronze.riders_raw r ON o.rider_id = r.rider_id
LEFT JOIN bronze.experiment_raw e ON o.customer_id = e.customer_id;


-- CHECK 9: Exact date boundaries & night-store alignment (DELIVERED vs REFUNDED)
WITH ist_orders AS (
    SELECT DISTINCT
        order_id, store_id, status, LOWER(TRIM(is_test)) AS is_test,
        CASE
            WHEN created_at LIKE '%Z'
                THEN CAST(REPLACE(REPLACE(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP)
                     + INTERVAL '5 hours 30 minutes'
            ELSE CAST(created_at AS TIMESTAMP)
        END AS created_ist
    FROM bronze.orders_raw
)
SELECT
    status,
    (created_ist >= TIMESTAMP '2026-09-28 00:00:00') AS post_launch,
    (HOUR(created_ist) < 4) AS is_night,
    s.night_enabled,
    COUNT(*) AS unique_orders,
    MIN(created_ist) AS min_ist,
    MAX(created_ist) AS max_ist
FROM ist_orders i
LEFT JOIN bronze.stores_raw s ON i.store_id = s.store_id
WHERE is_test = 'false'
GROUP BY ALL
ORDER BY status, post_launch, is_night, s.night_enabled;



-- CHECK 7B: Full Check 7 breakdown (stacked vertically so nothing hides behind ...)
WITH parents AS (
    SELECT DISTINCT
        order_id, status,
        TRY_CAST(gmv AS DOUBLE) AS parent_gmv,
        TRY_CAST(discount AS DOUBLE) AS parent_discount
    FROM bronze.orders_raw
    WHERE status != 'REFUNDED'
),
refunds AS (
    SELECT DISTINCT
        order_id,
        REGEXP_REPLACE(order_id, '-R$', '') AS parent_id,
        TRY_CAST(gmv AS DOUBLE) AS refund_gmv
    FROM bronze.orders_raw
    WHERE status = 'REFUNDED'
)
SELECT 'unique_refunds'          AS metric, COUNT(*) AS cnt FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id
UNION ALL SELECT 'parent_delivered',         COUNT(*) FILTER (WHERE p.status = 'DELIVERED') FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id
UNION ALL SELECT 'parent_cancelled',         COUNT(*) FILTER (WHERE p.status = 'CANCELLED') FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id
UNION ALL SELECT 'full_refund_matches_gmv',  COUNT(*) FILTER (WHERE ABS(r.refund_gmv + p.parent_gmv) < 0.02) FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id
UNION ALL SELECT 'full_refund_matches_paid', COUNT(*) FILTER (WHERE ABS(r.refund_gmv + (p.parent_gmv - p.parent_discount)) < 0.02) FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id
UNION ALL SELECT 'partial_refund_lt_gmv',    COUNT(*) FILTER (WHERE ABS(r.refund_gmv) < p.parent_gmv - 0.02) FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id
UNION ALL SELECT 'refund_exceeds_gmv',       COUNT(*) FILTER (WHERE ABS(r.refund_gmv) > p.parent_gmv + 0.02) FROM refunds r LEFT JOIN parents p ON r.parent_id = p.order_id;


-- CHECK 8B: Confirm whether ALL 900 missing customers/exp_users are just test orders
SELECT
    LOWER(TRIM(o.is_test)) AS is_test,
    COUNT(DISTINCT o.order_id) FILTER (WHERE c.customer_id IS NULL) AS missing_customer,
    COUNT(DISTINCT o.order_id) FILTER (WHERE e.customer_id IS NULL) AS missing_exp_user
FROM bronze.orders_raw o
LEFT JOIN bronze.customers_raw c ON o.customer_id = c.customer_id
LEFT JOIN bronze.experiment_raw e ON o.customer_id = e.customer_id
GROUP BY 1;


-- CHECK 10: Quick look at experiment_raw groups & assignment dates
SELECT experiment_group, assigned_at, COUNT(*) AS users
FROM bronze.experiment_raw
GROUP BY ALL
ORDER BY experiment_group, assigned_at;