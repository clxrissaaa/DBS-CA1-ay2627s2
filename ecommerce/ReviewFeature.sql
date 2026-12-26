-- =====================================================================
-- ST0525 DBS CA1 - Feature 1: Review Management
-- ---------------------------------------------------------------------
-- Run AFTER CreateDbTable.sql and SeedData.sql.
--
--   * Tables / indexes use IF NOT EXISTS (existing rows are preserved).
--   * Missing foreign keys (e.g. after re-running CreateDbTable.sql) are
--     re-added; existing ones are left alone (section 2).
--   * Functions use CREATE OR REPLACE (only the code is replaced).
-- The five original tables (member, member_role, product, sale_order,
-- sale_order_item) are NOT modified.
--
-- Error handling convention (used by the Node.js backend):
--   SQLSTATE 22023 (invalid_parameter_value) -> invalid input       (HTTP 400)
--   SQLSTATE P0002 (no_data_found)           -> record not found    (HTTP 404)
--   SQLSTATE 42501 (insufficient_privilege)  -> not owner / not eligible (HTTP 403)
-- =====================================================================


-- =====================================================================
-- 1. TABLES
-- =====================================================================

-- A member's review of a product they purchased (COMPLETED order).
-- Column names match productModel.getProductWithReviews.
CREATE TABLE IF NOT EXISTS public.review (
    id          SERIAL PRIMARY KEY,                -- auto-numbered review ID
    member_id   INTEGER NOT NULL,                  -- who wrote it (the author)
    product_id  INTEGER NOT NULL,                  -- which product it is about
    rating      INTEGER NOT NULL,                  -- 1 to 5 stars
    review_text TEXT    NOT NULL,
    created_at  TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),  -- when first posted
    updated_at  TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),  -- shown as "Last Updated"
    CONSTRAINT fk_review_member  FOREIGN KEY (member_id)  REFERENCES public.member(id),
    CONSTRAINT fk_review_product FOREIGN KEY (product_id) REFERENCES public.product(id),
    CONSTRAINT chk_review_rating CHECK (rating BETWEEN 1 AND 5),          -- no 0 or 6 stars
    CONSTRAINT chk_review_text_not_blank CHECK (BTRIM(review_text) <> '') -- no empty/space-only text
);

-- Comments on a review (functionality implemented in Feature 2).
-- ON DELETE CASCADE on review_id: deleting a review deletes its comments.
-- ON DELETE CASCADE on parent_comment_id: deleting a comment deletes its replies.
CREATE TABLE IF NOT EXISTS public.comment (
    id                SERIAL PRIMARY KEY,
    review_id         INTEGER NOT NULL,        -- the review this comment belongs to
    member_id         INTEGER NOT NULL,        -- who wrote the comment
    parent_comment_id INTEGER DEFAULT NULL,    -- NULL = top-level comment; otherwise the comment it replies to
    comment_text      TEXT    NOT NULL,
    created_at        TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),
    CONSTRAINT fk_comment_review FOREIGN KEY (review_id)
        REFERENCES public.review(id) ON DELETE CASCADE,
    CONSTRAINT fk_comment_member FOREIGN KEY (member_id)
        REFERENCES public.member(id),
    CONSTRAINT fk_comment_parent FOREIGN KEY (parent_comment_id)
        REFERENCES public.comment(id) ON DELETE CASCADE,
    CONSTRAINT chk_comment_text_not_blank CHECK (BTRIM(comment_text) <> '')
);


-- =====================================================================
-- 2. RESTORE MISSING FOREIGN KEYS
-- ---------------------------------------------------------------------
-- If CreateDbTable.sql is re-run, its "DROP TABLE member/product ... CASCADE"
-- also drops the foreign keys on review/comment that point to those tables
-- (the review/comment tables and their rows are kept). CREATE TABLE IF NOT
-- EXISTS above would then skip the table and not recreate them, so each
-- foreign key is checked here and re-added only if it is missing.
--
-- No rows are deleted. Each key is added as NOT VALID (enforced for new and
-- changed rows) and then validated against existing rows. If old rows refer to
-- a member/product/review that no longer exists, validation fails, the key is
-- kept as NOT VALID and a WARNING lists what to fix.
-- =====================================================================
DO $$
DECLARE
    fk RECORD;
BEGIN
    FOR fk IN
        SELECT * FROM (VALUES
            ('public.review',  'fk_review_member',  'FOREIGN KEY (member_id) REFERENCES public.member(id)'),
            ('public.review',  'fk_review_product', 'FOREIGN KEY (product_id) REFERENCES public.product(id)'),
            ('public.comment', 'fk_comment_review', 'FOREIGN KEY (review_id) REFERENCES public.review(id) ON DELETE CASCADE'),
            ('public.comment', 'fk_comment_member', 'FOREIGN KEY (member_id) REFERENCES public.member(id)'),
            ('public.comment', 'fk_comment_parent', 'FOREIGN KEY (parent_comment_id) REFERENCES public.comment(id) ON DELETE CASCADE')
        ) AS t(table_name, constraint_name, definition)
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_constraint
            WHERE conrelid = fk.table_name::regclass
            AND conname = fk.constraint_name
        ) THEN
            EXECUTE format('ALTER TABLE %s ADD CONSTRAINT %I %s NOT VALID',
                           fk.table_name, fk.constraint_name, fk.definition);
            BEGIN
                EXECUTE format('ALTER TABLE %s VALIDATE CONSTRAINT %I',
                               fk.table_name, fk.constraint_name);
                RAISE NOTICE 'Restored missing foreign key %.', fk.constraint_name;
            EXCEPTION WHEN foreign_key_violation THEN
                RAISE WARNING 'Restored foreign key % as NOT VALID: some existing rows in % refer to records that no longer exist. New rows are still checked. After fixing those rows, run: ALTER TABLE % VALIDATE CONSTRAINT %;',
                              fk.constraint_name, fk.table_name, fk.table_name, fk.constraint_name;
            END;
        END IF;
    END LOOP;
END;
$$;


-- =====================================================================
-- 3. INDEXES (PostgreSQL does not index foreign keys automatically)
-- =====================================================================
CREATE INDEX IF NOT EXISTS idx_review_member_id  ON public.review(member_id);
CREATE INDEX IF NOT EXISTS idx_review_product_id ON public.review(product_id);
CREATE INDEX IF NOT EXISTS idx_comment_review_id ON public.comment(review_id);
CREATE INDEX IF NOT EXISTS idx_comment_parent_id ON public.comment(parent_comment_id);


-- =====================================================================
-- 4. FUNCTIONS
-- =====================================================================

-- ---------------------------------------------------------------------
-- create_review(member_id, product_id, rating, review_text) -> TEXT
-- Creates a review if the member bought the product in a COMPLETED order.
-- Example: SELECT create_review(2, 1, 5, 'Great bottle!');
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_review(
    p_member_id   INTEGER,
    p_product_id  INTEGER,
    p_rating      NUMERIC,
    p_review_text TEXT
)
RETURNS TEXT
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


-- ---------------------------------------------------------------------
-- update_review(member_id, review_id, rating, review_text) -> TEXT
-- Updates rating/text of a review owned by the member; refreshes updated_at.
-- Example: SELECT update_review(2, 1, 4, 'Still good after 3 months.');
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_review(
    p_member_id   INTEGER,
    p_review_id   INTEGER,
    p_rating      NUMERIC,
    p_review_text TEXT
)
RETURNS TEXT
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


-- ---------------------------------------------------------------------
-- delete_review(member_id, review_id) -> TEXT
-- Deletes a review owned by the member. Its comments (and replies) are
-- removed automatically by the ON DELETE CASCADE foreign keys.
-- Example: SELECT delete_review(2, 1);
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.delete_review(
    p_member_id INTEGER,
    p_review_id INTEGER
)
RETURNS TEXT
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


-- ---------------------------------------------------------------------
-- get_reviews(member_id) -> TABLE
-- Returns all reviews written by the member, most recently updated first.
-- Returns zero rows if the member has no reviews.
-- Example: SELECT * FROM get_reviews(2);
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_reviews(
    p_member_id INTEGER
)
RETURNS TABLE (
    review_id    INTEGER,
    product_id   INTEGER,
    product_name VARCHAR,
    rating       INTEGER,
    review_text  TEXT,
    created_at   TIMESTAMP WITHOUT TIME ZONE,
    updated_at   TIMESTAMP WITHOUT TIME ZONE
)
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


-- ---------------------------------------------------------------------
-- get_reviewable_products(member_id) -> TABLE
-- Products the member purchased in at least one COMPLETED order,
-- i.e. the products they are eligible to review. Used by /review/create.
-- Example: SELECT * FROM get_reviewable_products(2);
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_reviewable_products(
    p_member_id INTEGER
)
RETURNS TABLE (
    product_id   INTEGER,
    product_name VARCHAR
)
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
