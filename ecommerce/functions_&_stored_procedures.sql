--
-- PostgreSQL database dump
--

\restrict RtfBbsOfnb26Vf2a5l2NitVljqJX9NwxhwN1vwnqbatuid9AcobKWLRq2FZ6nPp

-- Dumped from database version 18.6
-- Dumped by pg_dump version 18.6

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: create_comment(integer, integer, text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.create_comment(p_member_id integer, p_review_id integer, p_comment_text text, p_parent_comment_id integer DEFAULT NULL::integer) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_review_author  INTEGER;  -- member who wrote the review
    v_parent_review  INTEGER;  -- review the parent comment belongs to
    v_parent_author  INTEGER;  -- member who wrote the parent comment
    v_new_id         INTEGER;
BEGIN
    -- Input validation
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    IF p_review_id IS NULL THEN
        RAISE EXCEPTION 'Review ID is required.' USING ERRCODE = '22023';
    END IF;

    IF p_comment_text IS NULL OR BTRIM(p_comment_text) = '' THEN
        RAISE EXCEPTION 'Comment text cannot be empty.' USING ERRCODE = '22023';
    END IF;

    -- Find the review's author. FOR SHARE stops the review being deleted
    -- while this comment is being added.
    SELECT member_id INTO v_review_author
    FROM public.review
    WHERE id = p_review_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review % does not exist.', p_review_id USING ERRCODE = 'P0002';
    END IF;

    IF p_parent_comment_id IS NULL THEN
        -- Top-level comment: the review author may not comment on their own review
        IF v_review_author = p_member_id THEN
            RAISE EXCEPTION 'You cannot comment on your own review. You can only reply to comments from other members.'
                USING ERRCODE = '42501';
        END IF;
    ELSE
        -- Reply: the parent comment must exist (locked so it cannot be deleted meanwhile)
        SELECT review_id, member_id INTO v_parent_review, v_parent_author
        FROM public.comment
        WHERE id = p_parent_comment_id
        FOR SHARE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Comment % does not exist.', p_parent_comment_id USING ERRCODE = 'P0002';
        END IF;

        -- The parent comment must be on the same review
        IF v_parent_review <> p_review_id THEN
            RAISE EXCEPTION 'Comment % does not belong to review %.', p_parent_comment_id, p_review_id
                USING ERRCODE = '22023';
        END IF;

        -- The review author may only reply to other members' comments
        IF v_review_author = p_member_id AND v_parent_author = p_member_id THEN
            RAISE EXCEPTION 'As the review author, you can only reply to comments from other members.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    INSERT INTO public.comment (review_id, member_id, parent_comment_id, comment_text)
    VALUES (p_review_id, p_member_id, p_parent_comment_id, BTRIM(p_comment_text))
    RETURNING id INTO v_new_id;

    IF p_parent_comment_id IS NULL THEN
        RETURN FORMAT('Comment %s created successfully.', v_new_id);
    END IF;
    RETURN FORMAT('Reply %s to comment %s created successfully.', v_new_id, p_parent_comment_id);
END;
$$;


--
-- Name: create_review(integer, integer, numeric, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.create_review(p_member_id integer, p_product_id integer, p_rating numeric, p_review_text text) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_new_id INTEGER;
BEGIN
    -- Input validation
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    IF p_product_id IS NULL THEN
        RAISE EXCEPTION 'Please select a product to review.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.product WHERE id = p_product_id) THEN
        RAISE EXCEPTION 'Product % does not exist.', p_product_id USING ERRCODE = 'P0002';
    END IF;

    IF p_rating IS NULL OR p_rating <> TRUNC(p_rating) OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Rating must be a whole number between 1 and 5.' USING ERRCODE = '22023';
    END IF;

    IF p_review_text IS NULL OR BTRIM(p_review_text) = '' THEN
        RAISE EXCEPTION 'Review text cannot be empty.' USING ERRCODE = '22023';
    END IF;

    -- Business rule: product must be in one of the member's COMPLETED orders
    IF NOT EXISTS (
        SELECT 1
        FROM public.sale_order so
        JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
        WHERE so.member_id = p_member_id
        AND soi.product_id = p_product_id
        AND so.status = 'COMPLETED'
    ) THEN
        -- Distinguish "bought but not completed" from "never bought"
        IF EXISTS (
            SELECT 1
            FROM public.sale_order so
            JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
            WHERE so.member_id = p_member_id
            AND soi.product_id = p_product_id
        ) THEN
            RAISE EXCEPTION 'Your order for this product is not COMPLETED, so it cannot be reviewed yet.'
                USING ERRCODE = '42501';
        ELSE
            RAISE EXCEPTION 'You can only review products you have purchased.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    INSERT INTO public.review (member_id, product_id, rating, review_text)
    VALUES (p_member_id, p_product_id, p_rating::INTEGER, BTRIM(p_review_text))
    RETURNING id INTO v_new_id;

    RETURN FORMAT('Review %s created successfully.', v_new_id);
END;
$$;


--
-- Name: delete_comment(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delete_comment(p_member_id integer, p_comment_id integer) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_owner_id    INTEGER;
    v_reply_count INTEGER;
BEGIN
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    IF p_comment_id IS NULL THEN
        RAISE EXCEPTION 'Comment ID is required.' USING ERRCODE = '22023';
    END IF;

    -- Lock the row so a concurrent delete/reply cannot interfere
    SELECT member_id INTO v_owner_id
    FROM public.comment
    WHERE id = p_comment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Comment % does not exist.', p_comment_id USING ERRCODE = 'P0002';
    END IF;

    -- Authorisation: only the author may delete
    IF v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You are not authorised to delete this comment.' USING ERRCODE = '42501';
    END IF;

    -- Count all replies underneath this comment (any depth) for the message.
    -- Same recursive idea as get_comments, starting from this comment.
    WITH RECURSIVE replies (id) AS (
        SELECT c.id
        FROM public.comment c
        WHERE c.parent_comment_id = p_comment_id

        UNION              -- UNION (not UNION ALL) also stops any loop on bad data

        SELECT c.id
        FROM public.comment c
        JOIN replies r ON c.parent_comment_id = r.id
    )
    SELECT COUNT(*) INTO v_reply_count FROM replies;

    DELETE FROM public.comment WHERE id = p_comment_id;  -- replies cascade

    RETURN FORMAT('Comment %s deleted successfully, along with %s associated reply(ies).',
                  p_comment_id, v_reply_count);
END;
$$;


--
-- Name: delete_review(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delete_review(p_member_id integer, p_review_id integer) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_owner_id      INTEGER;
    v_comment_count INTEGER;
BEGIN
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    IF p_review_id IS NULL THEN
        RAISE EXCEPTION 'Review ID is required.' USING ERRCODE = '22023';
    END IF;

    SELECT member_id INTO v_owner_id
    FROM public.review
    WHERE id = p_review_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review % does not exist.', p_review_id USING ERRCODE = 'P0002';
    END IF;

    -- Authorisation: only the author may delete
    IF v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You are not authorised to delete this review.' USING ERRCODE = '42501';
    END IF;

    -- Count comments (incl. replies) for the message; they are all linked by review_id
    SELECT COUNT(*) INTO v_comment_count
    FROM public.comment
    WHERE review_id = p_review_id;

    DELETE FROM public.review WHERE id = p_review_id;  -- comments cascade

    RETURN FORMAT('Review %s deleted successfully, along with %s associated comment(s).',
                  p_review_id, v_comment_count);
END;
$$;


--
-- Name: get_comments(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_comments(p_review_id integer) RETURNS TABLE(comment_id integer, review_id integer, parent_comment_id integer, member_id integer, member_username character varying, comment_text text, created_at timestamp without time zone, depth integer)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF p_review_id IS NULL THEN
        RAISE EXCEPTION 'Review ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.review r WHERE r.id = p_review_id) THEN
        RAISE EXCEPTION 'Review % does not exist.', p_review_id USING ERRCODE = 'P0002';
    END IF;

    -- Recursive query: start with the top-level comments, then repeatedly
    -- add the replies of the rows found so far, until no more replies exist.
    -- CTE columns are named differently from the OUT columns (and every
    -- column is qualified) to avoid clashing with the OUT column names.
    RETURN QUERY
    WITH RECURSIVE thread (id, lvl, sort_path) AS (
        -- Step 1 (anchor): top-level comments on this review
        SELECT c.id,
               0,
               ARRAY[c.id]                          -- path from the top comment down to this one
        FROM public.comment c
        WHERE c.review_id = p_review_id
        AND c.parent_comment_id IS NULL

        UNION ALL

        -- Step 2 (recursive): replies to any comment already in "thread"
        SELECT c.id,
               t.lvl + 1,
               t.sort_path || c.id                  -- parent's path + this comment's id
        FROM public.comment c
        JOIN thread t ON c.parent_comment_id = t.id
        WHERE c.review_id = p_review_id
        AND NOT c.id = ANY (t.sort_path)            -- safety: never loop on bad data
    )
    SELECT c.id,
           c.review_id,
           c.parent_comment_id,
           c.member_id,
           m.username::VARCHAR,
           c.comment_text,
           c.created_at,
           t.lvl
    FROM thread t
    JOIN public.comment c ON c.id = t.id
    JOIN public.member  m ON m.id = c.member_id     -- commenter's username
    -- Sorting by the path puts each reply directly under its parent.
    -- IDs increase over time, so siblings appear oldest first.
    ORDER BY t.sort_path ASC;
END;
$$;


--
-- Name: get_reviewable_products(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_reviewable_products(p_member_id integer) RETURNS TABLE(product_id integer, product_name character varying)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member m WHERE m.id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Join orders -> order items -> products, keep only this member's COMPLETED orders.
    -- DISTINCT: a product bought in several orders is listed once.
    RETURN QUERY
    SELECT DISTINCT p.id,
                    p.name::VARCHAR
    FROM public.sale_order so
    JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
    JOIN public.product p           ON p.id = soi.product_id
    WHERE so.member_id = p_member_id
    AND so.status = 'COMPLETED'
    ORDER BY p.name::VARCHAR ASC;
END;
$$;


--
-- Name: get_reviews(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_reviews(p_member_id integer) RETURNS TABLE(review_id integer, product_id integer, product_name character varying, rating integer, review_text text, created_at timestamp without time zone, updated_at timestamp without time zone)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member m WHERE m.id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Columns are qualified (r., p.) to avoid clashing with the OUT column names
    RETURN QUERY
    SELECT r.id,
           r.product_id,
           p.name::VARCHAR,
           r.rating,
           r.review_text,
           r.created_at,
           r.updated_at
    FROM public.review r
    JOIN public.product p ON p.id = r.product_id
    WHERE r.member_id = p_member_id
    ORDER BY r.updated_at DESC, r.id DESC;
END;
$$;


--
-- Name: get_sale_order_summary(character varying, character varying, character varying, character varying, character varying, character varying, date, date, character varying, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_sale_order_summary(p_group_by character varying DEFAULT 'NONE'::character varying, p_sort_by character varying DEFAULT 'ORDER_DATE'::character varying, p_sort_dir character varying DEFAULT 'DESC'::character varying, p_gender character varying DEFAULT NULL::character varying, p_product_type character varying DEFAULT NULL::character varying, p_age_group character varying DEFAULT NULL::character varying, p_start_date date DEFAULT NULL::date, p_end_date date DEFAULT NULL::date, p_status character varying DEFAULT NULL::character varying, p_limit integer DEFAULT NULL::integer) RETURNS TABLE(group_label character varying, order_id integer, order_datetime timestamp without time zone, order_status character varying, member_id integer, username character varying, gender character varying, age_at_order integer, age_group character varying, product_id integer, product_name character varying, product_type character varying, unit_price numeric, order_count integer, orders_with_items integer, member_count integer, total_quantity numeric, total_spending numeric, avg_order_value numeric, latest_order_date timestamp without time zone)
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


--
-- Name: update_review(integer, integer, numeric, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.update_review(p_member_id integer, p_review_id integer, p_rating numeric, p_review_text text) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_owner_id INTEGER;
BEGIN
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    IF p_review_id IS NULL THEN
        RAISE EXCEPTION 'Review ID is required.' USING ERRCODE = '22023';
    END IF;

    IF p_rating IS NULL OR p_rating <> TRUNC(p_rating) OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Rating must be a whole number between 1 and 5.' USING ERRCODE = '22023';
    END IF;

    IF p_review_text IS NULL OR BTRIM(p_review_text) = '' THEN
        RAISE EXCEPTION 'Review text cannot be empty.' USING ERRCODE = '22023';
    END IF;

    -- Lock the row so a concurrent delete/update cannot interfere
    SELECT member_id INTO v_owner_id
    FROM public.review
    WHERE id = p_review_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review % does not exist.', p_review_id USING ERRCODE = 'P0002';
    END IF;

    -- Authorisation: only the author may update
    IF v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You are not authorised to update this review.' USING ERRCODE = '42501';
    END IF;

    UPDATE public.review
    SET rating      = p_rating::INTEGER,
        review_text = BTRIM(p_review_text),
        updated_at  = NOW()
    WHERE id = p_review_id;

    RETURN FORMAT('Review %s updated successfully.', p_review_id);
END;
$$;


--
-- Name: comment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.comment (
    id integer NOT NULL,
    review_id integer NOT NULL,
    member_id integer NOT NULL,
    parent_comment_id integer,
    comment_text text NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_comment_text_not_blank CHECK ((btrim(comment_text) <> ''::text))
);


--
-- Name: comment_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.comment_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: comment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.comment_id_seq OWNED BY public.comment.id;


--
-- Name: member; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.member (
    id integer NOT NULL,
    username character varying(50) NOT NULL,
    email character varying(50) NOT NULL,
    dob date NOT NULL,
    password character varying(255) NOT NULL,
    role integer NOT NULL,
    gender character(1) NOT NULL
);


--
-- Name: member_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.member_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: member_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.member_id_seq OWNED BY public.member.id;


--
-- Name: member_role; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.member_role (
    id integer NOT NULL,
    name character varying(25)
);


--
-- Name: member_role_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.member_role_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: member_role_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.member_role_id_seq OWNED BY public.member_role.id;


--
-- Name: product; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product (
    id integer NOT NULL,
    name character varying(255),
    description text,
    unit_price numeric NOT NULL,
    stock_quantity numeric DEFAULT 0 NOT NULL,
    country character varying(100),
    product_type character varying(50),
    image_url character varying(255) DEFAULT '/images/product.png'::character varying,
    manufactured_on timestamp without time zone
);


--
-- Name: product_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.product_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: product_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.product_id_seq OWNED BY public.product.id;


--
-- Name: review; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.review (
    id integer NOT NULL,
    member_id integer NOT NULL,
    product_id integer NOT NULL,
    rating integer NOT NULL,
    review_text text NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    updated_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_review_rating CHECK (((rating >= 1) AND (rating <= 5))),
    CONSTRAINT chk_review_text_not_blank CHECK ((btrim(review_text) <> ''::text))
);


--
-- Name: review_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.review_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: review_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.review_id_seq OWNED BY public.review.id;


--
-- Name: sale_order; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sale_order (
    id integer NOT NULL,
    member_id integer,
    order_datetime timestamp without time zone NOT NULL,
    status character varying(10)
);


--
-- Name: sale_order_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.sale_order_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sale_order_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.sale_order_id_seq OWNED BY public.sale_order.id;


--
-- Name: sale_order_item; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sale_order_item (
    id integer NOT NULL,
    sale_order_id integer NOT NULL,
    product_id integer NOT NULL,
    quantity numeric NOT NULL
);


--
-- Name: sale_order_item_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.sale_order_item_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sale_order_item_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.sale_order_item_id_seq OWNED BY public.sale_order_item.id;


--
-- Name: comment id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comment ALTER COLUMN id SET DEFAULT nextval('public.comment_id_seq'::regclass);


--
-- Name: member id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member ALTER COLUMN id SET DEFAULT nextval('public.member_id_seq'::regclass);


--
-- Name: member_role id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member_role ALTER COLUMN id SET DEFAULT nextval('public.member_role_id_seq'::regclass);


--
-- Name: product id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product ALTER COLUMN id SET DEFAULT nextval('public.product_id_seq'::regclass);


--
-- Name: review id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.review ALTER COLUMN id SET DEFAULT nextval('public.review_id_seq'::regclass);


--
-- Name: sale_order id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order ALTER COLUMN id SET DEFAULT nextval('public.sale_order_id_seq'::regclass);


--
-- Name: sale_order_item id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order_item ALTER COLUMN id SET DEFAULT nextval('public.sale_order_item_id_seq'::regclass);


--
-- Name: comment comment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comment
    ADD CONSTRAINT comment_pkey PRIMARY KEY (id);


--
-- Name: member member_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member
    ADD CONSTRAINT member_email_key UNIQUE (email);


--
-- Name: member member_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member
    ADD CONSTRAINT member_pkey PRIMARY KEY (id);


--
-- Name: member_role member_role_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member_role
    ADD CONSTRAINT member_role_pkey PRIMARY KEY (id);


--
-- Name: member member_username_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member
    ADD CONSTRAINT member_username_key UNIQUE (username);


--
-- Name: product product_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product
    ADD CONSTRAINT product_pkey PRIMARY KEY (id);


--
-- Name: review review_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.review
    ADD CONSTRAINT review_pkey PRIMARY KEY (id);


--
-- Name: sale_order_item sale_order_item_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order_item
    ADD CONSTRAINT sale_order_item_pkey PRIMARY KEY (id);


--
-- Name: sale_order sale_order_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order
    ADD CONSTRAINT sale_order_pkey PRIMARY KEY (id);


--
-- Name: idx_comment_parent_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_comment_parent_id ON public.comment USING btree (parent_comment_id);


--
-- Name: idx_comment_review_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_comment_review_id ON public.comment USING btree (review_id);


--
-- Name: idx_review_member_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_review_member_id ON public.review USING btree (member_id);


--
-- Name: idx_review_product_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_review_product_id ON public.review USING btree (product_id);


--
-- Name: comment fk_comment_member; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comment
    ADD CONSTRAINT fk_comment_member FOREIGN KEY (member_id) REFERENCES public.member(id);


--
-- Name: comment fk_comment_parent; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comment
    ADD CONSTRAINT fk_comment_parent FOREIGN KEY (parent_comment_id) REFERENCES public.comment(id) ON DELETE CASCADE;


--
-- Name: comment fk_comment_review; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comment
    ADD CONSTRAINT fk_comment_review FOREIGN KEY (review_id) REFERENCES public.review(id) ON DELETE CASCADE;


--
-- Name: member fk_member_role_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.member
    ADD CONSTRAINT fk_member_role_id FOREIGN KEY (role) REFERENCES public.member_role(id);


--
-- Name: review fk_review_member; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.review
    ADD CONSTRAINT fk_review_member FOREIGN KEY (member_id) REFERENCES public.member(id);


--
-- Name: review fk_review_product; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.review
    ADD CONSTRAINT fk_review_product FOREIGN KEY (product_id) REFERENCES public.product(id);


--
-- Name: sale_order_item fk_sale_order_item_product; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order_item
    ADD CONSTRAINT fk_sale_order_item_product FOREIGN KEY (product_id) REFERENCES public.product(id);


--
-- Name: sale_order_item fk_sale_order_item_sale_order; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order_item
    ADD CONSTRAINT fk_sale_order_item_sale_order FOREIGN KEY (sale_order_id) REFERENCES public.sale_order(id);


--
-- Name: sale_order fk_sale_order_member; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sale_order
    ADD CONSTRAINT fk_sale_order_member FOREIGN KEY (member_id) REFERENCES public.member(id);


--
-- PostgreSQL database dump complete
--

\unrestrict RtfBbsOfnb26Vf2a5l2NitVljqJX9NwxhwN1vwnqbatuid9AcobKWLRq2FZ6nPp

