-- =====================================================================
-- ST0525 DBS CA1 - Feature 3: Admin Dashboard
-- ---------------------------------------------------------------------
-- Run AFTER CreateDbTable.sql and SeedData.sql.
--
--   * Functions use CREATE OR REPLACE (only the code is replaced).
--   * No tables are created or modified here.
--
-- Error handling convention (same as ReviewFeature.sql / CommentFeature.sql):
--   SQLSTATE 22023 (invalid_parameter_value) -> invalid input (HTTP 400)
--
-- DESIGN ASSUMPTIONS
--   1. Spending = sale_order_item.quantity x product.unit_price.
--      The database does not store the price paid at the time of purchase,
--      so the product's CURRENT unit price is used.
--   2. Age = the member's age on the date of the order (from member.dob and
--      sale_order.order_datetime), so each order is counted in the age group
--      the member was in when they bought it. A member whose birthday falls
--      between two orders can therefore appear in two age groups.
--   3. Status: when p_status is not given, CANCELLED orders are EXCLUDED
--      (all other statuses are included). Pass a status (e.g. 'CANCELLED')
--      to see only that status, or 'ALL' to include every status.
--   4. Orders with no sale_order_item rows have no products or amount.
--      They ARE counted in order_count, but NOT in orders_with_items,
--      total_quantity, total_spending or avg_order_value, and they are left
--      out of product-based groupings (PRODUCT, PRODUCT_TYPE) and whenever
--      a product type filter is used.
-- =====================================================================


-- =====================================================================
-- 1. FUNCTIONS
-- =====================================================================

-- ---------------------------------------------------------------------
-- get_sale_order_summary(...) -> TABLE
-- Joins member -> sale_order -> sale_order_item -> product, applies the
-- optional filters, then groups, summarises and sorts the result.
--
-- p_group_by   (default 'NONE')       one row per ...
--   NONE          order line (an order with no items appears as one row)
--   MEMBER        member              (e.g. average order value per member)
--   PRODUCT       product             (e.g. sales volume / top-selling products)
--   PRODUCT_TYPE  product type
--   AGE_GROUP     age group at order  (e.g. total spending per age group)
--   GENDER        gender
--   OVERALL       one row for everything (dashboard stat cards)
--
-- p_sort_by    (default 'ORDER_DATE')
--   ORDER_DATE, ORDER_COUNT, TOTAL_SPENDING, TOTAL_QUANTITY,
--   AVG_ORDER_VALUE, NAME
-- p_sort_dir   (default 'DESC')       'ASC' or 'DESC'
--
-- Filters (NULL or '' = not filtered; all filters can be combined):
--   p_gender        'M' / 'F'
--   p_product_type  e.g. 'Insulated Bottle'
--   p_age_group     'Under 18', '18-24', '25-34', '35-44', '45-54', '55+'
--   p_start_date    orders on or after this date
--   p_end_date      orders on or before this date (the whole day is included)
--   p_status        see assumption 3 above
--   p_limit         return only the first N rows after sorting (e.g. top 5)
--
-- Summary columns (every mode):
--   order_count        number of different orders (COUNT DISTINCT, so an
--                      order with several items is counted once)
--   orders_with_items  orders that contain at least one product
--   member_count       number of different members
--   total_quantity     units sold (sales volume)
--   total_spending     SUM(quantity x unit_price)
--   avg_order_value    total_spending / orders_with_items (2 d.p.)
--   latest_order_date  most recent order in the group
-- Detail columns (order_id, username, product_name, ...) are filled in only
-- when they have a single value for the row, e.g. product_name in PRODUCT
-- mode; otherwise they are NULL.
--
-- Examples:
--   SELECT * FROM get_sale_order_summary();
--   SELECT * FROM get_sale_order_summary(p_group_by => 'PRODUCT',
--                 p_sort_by => 'TOTAL_QUANTITY', p_limit => 5);
--   SELECT * FROM get_sale_order_summary(p_group_by => 'AGE_GROUP',
--                 p_sort_by => 'TOTAL_SPENDING', p_gender => 'F');
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_sale_order_summary(
    p_group_by     VARCHAR DEFAULT 'NONE',
    p_sort_by      VARCHAR DEFAULT 'ORDER_DATE',
    p_sort_dir     VARCHAR DEFAULT 'DESC',
    p_gender       VARCHAR DEFAULT NULL,
    p_product_type VARCHAR DEFAULT NULL,
    p_age_group    VARCHAR DEFAULT NULL,
    p_start_date   DATE    DEFAULT NULL,
    p_end_date     DATE    DEFAULT NULL,
    p_status       VARCHAR DEFAULT NULL,
    p_limit        INTEGER DEFAULT NULL
)
RETURNS TABLE (
    group_label       VARCHAR,
    order_id          INTEGER,
    order_datetime    TIMESTAMP WITHOUT TIME ZONE,
    order_status      VARCHAR,
    member_id         INTEGER,
    username          VARCHAR,
    gender            VARCHAR,
    age_at_order      INTEGER,
    age_group         VARCHAR,
    product_id        INTEGER,
    product_name      VARCHAR,
    product_type      VARCHAR,
    unit_price        NUMERIC,
    order_count       INTEGER,
    orders_with_items INTEGER,
    member_count      INTEGER,
    total_quantity    NUMERIC,
    total_spending    NUMERIC,
    avg_order_value   NUMERIC,
    latest_order_date TIMESTAMP WITHOUT TIME ZONE
)
LANGUAGE plpgsql
AS $$
DECLARE
    -- Cleaned-up copies of the parameters (trimmed, upper-case, '' -> NULL)
    v_group        VARCHAR := UPPER(COALESCE(NULLIF(BTRIM(p_group_by), ''), 'NONE'));
    v_sort         VARCHAR := UPPER(COALESCE(NULLIF(BTRIM(p_sort_by),  ''), 'ORDER_DATE'));
    v_dir          VARCHAR := UPPER(COALESCE(NULLIF(BTRIM(p_sort_dir), ''), 'DESC'));
    v_gender       VARCHAR := UPPER(NULLIF(BTRIM(p_gender), ''));
    v_product_type VARCHAR := NULLIF(BTRIM(p_product_type), '');
    v_age_group    VARCHAR := NULLIF(BTRIM(p_age_group), '');
    v_status       VARCHAR := UPPER(NULLIF(BTRIM(p_status), ''));
BEGIN
    -- -----------------------------------------------------------------
    -- 1. Validate the options (invalid input -> SQLSTATE 22023)
    -- -----------------------------------------------------------------
    IF v_group NOT IN ('NONE', 'MEMBER', 'PRODUCT', 'PRODUCT_TYPE', 'AGE_GROUP', 'GENDER', 'OVERALL') THEN
        RAISE EXCEPTION 'Invalid group by "%". Use NONE, MEMBER, PRODUCT, PRODUCT_TYPE, AGE_GROUP, GENDER or OVERALL.', p_group_by
            USING ERRCODE = '22023';
    END IF;

    IF v_sort NOT IN ('ORDER_DATE', 'ORDER_COUNT', 'TOTAL_SPENDING', 'TOTAL_QUANTITY', 'AVG_ORDER_VALUE', 'NAME') THEN
        RAISE EXCEPTION 'Invalid sort by "%". Use ORDER_DATE, ORDER_COUNT, TOTAL_SPENDING, TOTAL_QUANTITY, AVG_ORDER_VALUE or NAME.', p_sort_by
            USING ERRCODE = '22023';
    END IF;

    IF v_dir NOT IN ('ASC', 'DESC') THEN
        RAISE EXCEPTION 'Invalid sort direction "%". Use ASC or DESC.', p_sort_dir USING ERRCODE = '22023';
    END IF;

    IF v_gender IS NOT NULL AND v_gender NOT IN ('M', 'F') THEN
        RAISE EXCEPTION 'Invalid gender "%". Use M or F.', p_gender USING ERRCODE = '22023';
    END IF;

    IF v_product_type IS NOT NULL THEN
        -- Use the spelling stored in the product table (input is case-insensitive)
        SELECT p.product_type INTO v_product_type
        FROM public.product p
        WHERE UPPER(p.product_type) = UPPER(v_product_type)
        LIMIT 1;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product type "%" does not exist.', p_product_type USING ERRCODE = '22023';
        END IF;
    END IF;

    IF v_age_group IS NOT NULL THEN
        SELECT g INTO v_age_group
        FROM UNNEST(ARRAY['Under 18', '18-24', '25-34', '35-44', '45-54', '55+']) AS g
        WHERE UPPER(g) = UPPER(v_age_group);
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Invalid age group "%". Use Under 18, 18-24, 25-34, 35-44, 45-54 or 55+.', p_age_group
                USING ERRCODE = '22023';
        END IF;
    END IF;

    IF v_status IS NOT NULL AND v_status <> 'ALL'
       AND NOT EXISTS (SELECT 1 FROM public.sale_order so WHERE so.status = v_status) THEN
        RAISE EXCEPTION 'Order status "%" does not exist.', p_status USING ERRCODE = '22023';
    END IF;

    IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_start_date > p_end_date THEN
        RAISE EXCEPTION 'Start date (%) cannot be after end date (%).', p_start_date, p_end_date
            USING ERRCODE = '22023';
    END IF;

    IF p_limit IS NOT NULL AND p_limit < 1 THEN
        RAISE EXCEPTION 'Limit must be at least 1.' USING ERRCODE = '22023';
    END IF;

    -- -----------------------------------------------------------------
    -- 2. Join, filter, group, summarise and sort - all in one query.
    -- CTE column names start with o_/m_/p_/l_/g_ so they never clash with
    -- the OUT column names above, and every column is qualified.
    -- -----------------------------------------------------------------
    RETURN QUERY
    WITH lines AS (
        -- Step A: one row per order line, with the values needed later.
        -- LEFT JOIN keeps orders that have no items (their product columns are NULL).
        SELECT so.id                  AS o_id,
               so.order_datetime      AS o_datetime,
               so.status              AS o_status,
               m.id                   AS m_id,
               m.username             AS m_username,
               m.gender               AS m_gender,
               DATE_PART('year', AGE(so.order_datetime::DATE, m.dob))::INTEGER AS m_age,
               soi.id                 AS l_id,
               p.id                   AS p_id,
               p.name                 AS p_name,
               p.product_type         AS p_type,
               p.unit_price           AS p_price,
               soi.quantity           AS l_qty,
               soi.quantity * p.unit_price AS l_total   -- assumption 1: current price
        FROM public.sale_order so
        JOIN public.member m                ON m.id = so.member_id
        LEFT JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
        LEFT JOIN public.product p           ON p.id = soi.product_id
        -- status (assumption 3)
        WHERE ((v_status IS NULL AND so.status IS DISTINCT FROM 'CANCELLED')
               OR v_status = 'ALL'
               OR so.status = v_status)
        -- date range; "< end date + 1" includes the whole end day
        AND (p_start_date IS NULL OR so.order_datetime >= p_start_date)
        AND (p_end_date IS NULL OR so.order_datetime < p_end_date + 1)
        -- gender and product type
        AND (v_gender IS NULL OR UPPER(m.gender) = v_gender)
        AND (v_product_type IS NULL OR p.product_type = v_product_type)
    ),
    lines_with_age_group AS (
        -- Step B: put each line's age-at-order into an age group, then filter on it
        SELECT l.*,
               CASE
                   WHEN l.m_age < 18 THEN 'Under 18'
                   WHEN l.m_age < 25 THEN '18-24'
                   WHEN l.m_age < 35 THEN '25-34'
                   WHEN l.m_age < 45 THEN '35-44'
                   WHEN l.m_age < 55 THEN '45-54'
                   ELSE '55+'
               END AS m_age_group
        FROM lines l
    ),
    filtered AS (
        SELECT a.*,
               -- Step C: the "group key" decides which rows are summarised together
               CASE v_group
                   WHEN 'NONE'         THEN LPAD(a.o_id::TEXT, 10, '0') || '-' || LPAD(COALESCE(a.l_id, 0)::TEXT, 10, '0')
                   WHEN 'MEMBER'       THEN a.m_id::TEXT
                   WHEN 'PRODUCT'      THEN a.p_id::TEXT
                   WHEN 'PRODUCT_TYPE' THEN COALESCE(a.p_type, '(none)')
                   WHEN 'AGE_GROUP'    THEN a.m_age_group
                   WHEN 'GENDER'       THEN UPPER(a.m_gender)
                   ELSE 'ALL'                                               -- OVERALL
               END AS g_key,
               -- Text shown in the group_label column
               CASE v_group
                   WHEN 'NONE'         THEN 'Order #' || a.o_id
                   WHEN 'MEMBER'       THEN a.m_username::TEXT
                   WHEN 'PRODUCT'      THEN a.p_name::TEXT
                   WHEN 'PRODUCT_TYPE' THEN COALESCE(a.p_type, '(none)')::TEXT
                   WHEN 'AGE_GROUP'    THEN a.m_age_group
                   WHEN 'GENDER'       THEN CASE UPPER(a.m_gender) WHEN 'M' THEN 'Male' WHEN 'F' THEN 'Female' ELSE a.m_gender::TEXT END
                   ELSE 'All orders'
               END AS g_label
        FROM lines_with_age_group a
        WHERE (v_age_group IS NULL OR a.m_age_group = v_age_group)
        -- product-based groupings only make sense for lines that have a product (assumption 4)
        AND NOT (v_group IN ('PRODUCT', 'PRODUCT_TYPE') AND a.p_id IS NULL)
    ),
    grouped AS (
        -- Step D: GROUP BY the key and calculate the summary columns
        SELECT f.g_key,
               MIN(f.g_label)                                         AS g_label,
               -- detail columns: only filled when they have one value for the group
               CASE WHEN v_group = 'NONE' THEN MIN(f.o_id)        END AS g_order_id,
               CASE WHEN v_group = 'NONE' THEN MIN(f.o_datetime)  END AS g_order_datetime,
               CASE WHEN v_group = 'NONE' THEN MIN(f.o_status)    END AS g_order_status,
               CASE WHEN v_group IN ('NONE', 'MEMBER') THEN MIN(f.m_id)       END AS g_member_id,
               CASE WHEN v_group IN ('NONE', 'MEMBER') THEN MIN(f.m_username) END AS g_username,
               CASE WHEN v_group IN ('NONE', 'MEMBER', 'GENDER') THEN MIN(f.m_gender) END AS g_gender,
               CASE WHEN v_group = 'NONE' THEN MIN(f.m_age)       END AS g_age,
               CASE WHEN v_group IN ('NONE', 'AGE_GROUP') THEN MIN(f.m_age_group) END AS g_age_group,
               CASE WHEN v_group IN ('NONE', 'PRODUCT') THEN MIN(f.p_id)    END AS g_product_id,
               CASE WHEN v_group IN ('NONE', 'PRODUCT') THEN MIN(f.p_name)  END AS g_product_name,
               CASE WHEN v_group IN ('NONE', 'PRODUCT', 'PRODUCT_TYPE') THEN MIN(f.p_type) END AS g_product_type,
               CASE WHEN v_group IN ('NONE', 'PRODUCT') THEN MIN(f.p_price) END AS g_unit_price,
               -- summary columns
               COUNT(DISTINCT f.o_id)                                          AS g_order_count,
               COUNT(DISTINCT f.o_id) FILTER (WHERE f.l_id IS NOT NULL)        AS g_orders_with_items,
               COUNT(DISTINCT f.m_id)                                          AS g_member_count,
               COALESCE(SUM(f.l_qty), 0)                                       AS g_total_quantity,
               COALESCE(SUM(f.l_total), 0)                                     AS g_total_spending,
               ROUND(SUM(f.l_total)
                     / NULLIF(COUNT(DISTINCT f.o_id) FILTER (WHERE f.l_id IS NOT NULL), 0), 2)
                                                                               AS g_avg_order_value,
               MAX(f.o_datetime)                                               AS g_latest
        FROM filtered f
        GROUP BY f.g_key
    )
    SELECT g.g_label::VARCHAR,
           g.g_order_id,
           g.g_order_datetime,
           g.g_order_status::VARCHAR,
           g.g_member_id,
           g.g_username::VARCHAR,
           g.g_gender::VARCHAR,
           g.g_age,
           g.g_age_group::VARCHAR,
           g.g_product_id,
           g.g_product_name::VARCHAR,
           g.g_product_type::VARCHAR,
           g.g_unit_price,
           g.g_order_count::INTEGER,
           g.g_orders_with_items::INTEGER,
           g.g_member_count::INTEGER,
           g.g_total_quantity,
           g.g_total_spending,
           g.g_avg_order_value,
           g.g_latest
    FROM grouped g
    -- Step E: sorting. Only one CASE below produces a value (the others are
    -- NULL for every row), so this sorts by the chosen column and direction
    -- without building SQL from text.
    ORDER BY
        CASE WHEN v_sort = 'ORDER_DATE' AND v_dir = 'ASC'  THEN g.g_latest END ASC  NULLS LAST,
        CASE WHEN v_sort = 'ORDER_DATE' AND v_dir = 'DESC' THEN g.g_latest END DESC NULLS LAST,
        CASE WHEN v_sort = 'NAME' AND v_dir = 'ASC'
             THEN COALESCE(g.g_username, g.g_label) END ASC  NULLS LAST,
        CASE WHEN v_sort = 'NAME' AND v_dir = 'DESC'
             THEN COALESCE(g.g_username, g.g_label) END DESC NULLS LAST,
        CASE WHEN v_dir = 'ASC' THEN
            CASE v_sort
                WHEN 'ORDER_COUNT'     THEN g.g_order_count::NUMERIC
                WHEN 'TOTAL_SPENDING'  THEN g.g_total_spending
                WHEN 'TOTAL_QUANTITY'  THEN g.g_total_quantity
                WHEN 'AVG_ORDER_VALUE' THEN g.g_avg_order_value
            END
        END ASC NULLS LAST,
        CASE WHEN v_dir = 'DESC' THEN
            CASE v_sort
                WHEN 'ORDER_COUNT'     THEN g.g_order_count::NUMERIC
                WHEN 'TOTAL_SPENDING'  THEN g.g_total_spending
                WHEN 'TOTAL_QUANTITY'  THEN g.g_total_quantity
                WHEN 'AVG_ORDER_VALUE' THEN g.g_avg_order_value
            END
        END DESC NULLS LAST,
        -- tie-breakers so equal values always come out in the same order
        g.g_label ASC,
        g.g_key ASC
    LIMIT p_limit;   -- LIMIT NULL = no limit
END;
$$;
