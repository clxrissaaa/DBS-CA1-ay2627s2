-- =====================================================================
-- ST0525 DATABASE SYSTEMS CA1
-- FEATURE 1: REVIEW MANAGEMENT
-- =====================================================================
-- Creates the review and comment tables, indexes and database functions.
-- These functions handle the creation, updating, deletion and retrieval
-- of product reviews.
--
-- Execution order:
-- 1. CreateDbTable.sql
-- 2. SeedData.sql
-- 3. ReviewFeature.sql
--
-- The five original database tables remain unchanged.
--
-- Error codes:
-- 22023 - Invalid input
-- P0002 - Record not found
-- 42501 - Not authorised or not eligible
-- =====================================================================


-- =====================================================================
-- 1. TABLE CREATION
-- =====================================================================

-- Stores product reviews submitted by members.
-- Each review is linked to the member who wrote it and the product
-- being reviewed. CHECK constraints ensure that ratings are between
-- 1 and 5 and that review text is not empty or whitespace-only.
CREATE TABLE IF NOT EXISTS public.review (
    id          SERIAL PRIMARY KEY,
    member_id   INTEGER NOT NULL,
    product_id  INTEGER NOT NULL,
    rating      INTEGER NOT NULL,
    review_text TEXT    NOT NULL,
    created_at  TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_review_member
        FOREIGN KEY (member_id) REFERENCES public.member(id),

    CONSTRAINT fk_review_product
        FOREIGN KEY (product_id) REFERENCES public.product(id),

    CONSTRAINT chk_review_rating
        CHECK (rating BETWEEN 1 AND 5),

    CONSTRAINT chk_review_text_not_blank
        CHECK (BTRIM(review_text) <> '')
);


-- Stores comments posted under product reviews.
-- Each comment is linked to a review and the member who posted it.
-- parent_comment_id allows members to reply to existing comments,
-- supporting multiple levels of nested discussion.
--
-- ON DELETE CASCADE automatically removes associated comments when
-- their review is deleted, and removes replies when their parent
-- comment is deleted.
CREATE TABLE IF NOT EXISTS public.comment (
    id                SERIAL PRIMARY KEY,
    review_id         INTEGER NOT NULL,
    member_id         INTEGER NOT NULL,
    parent_comment_id INTEGER DEFAULT NULL,
    comment_text      TEXT    NOT NULL,
    created_at        TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_comment_review
        FOREIGN KEY (review_id)
        REFERENCES public.review(id) ON DELETE CASCADE,

    CONSTRAINT fk_comment_member
        FOREIGN KEY (member_id)
        REFERENCES public.member(id),

    CONSTRAINT fk_comment_parent
        FOREIGN KEY (parent_comment_id)
        REFERENCES public.comment(id) ON DELETE CASCADE,

    CONSTRAINT chk_comment_text_not_blank
        CHECK (BTRIM(comment_text) <> '')
);


-- =====================================================================
-- 2. RESTORE MISSING FOREIGN KEYS
-- =====================================================================
-- Checks whether the required foreign key constraints exist and
-- restores any that are missing.
--
-- This is useful if CreateDbTable.sql is re-run because dropping
-- the original member or product tables may also remove foreign
-- key constraints that reference those tables.
--
-- NOT VALID allows a foreign key to be added without immediately
-- checking existing records. VALIDATE CONSTRAINT then checks the
-- existing records separately.
--
-- If existing records violate the relationship, a warning is displayed.
-- The NOT VALID constraint still checks new or updated records.
-- =====================================================================

DO $$
DECLARE
    fk RECORD;
BEGIN
    FOR fk IN
        SELECT * FROM (VALUES
            ('public.review',  'fk_review_member',
             'FOREIGN KEY (member_id) REFERENCES public.member(id)'),
            ('public.review',  'fk_review_product',
             'FOREIGN KEY (product_id) REFERENCES public.product(id)'),
            ('public.comment', 'fk_comment_review',
             'FOREIGN KEY (review_id) REFERENCES public.review(id) ON DELETE CASCADE'),
            ('public.comment', 'fk_comment_member',
             'FOREIGN KEY (member_id) REFERENCES public.member(id)'),
            ('public.comment', 'fk_comment_parent',
             'FOREIGN KEY (parent_comment_id) REFERENCES public.comment(id) ON DELETE CASCADE')
        ) AS t(table_name, constraint_name, definition)

    LOOP
        -- Checks the system catalogue and adds the foreign key
        -- only when the specified constraint does not already exist.
        IF NOT EXISTS (
            SELECT 1
            FROM pg_constraint
            WHERE conrelid = fk.table_name::regclass
            AND conname = fk.constraint_name
        ) THEN
            EXECUTE format(
                'ALTER TABLE %s ADD CONSTRAINT %I %s NOT VALID',
                fk.table_name,
                fk.constraint_name,
                fk.definition
            );

            BEGIN
                -- Checks existing records to ensure they satisfy
                -- the newly added foreign key relationship.
                EXECUTE format(
                    'ALTER TABLE %s VALIDATE CONSTRAINT %I',
                    fk.table_name,
                    fk.constraint_name
                );

                RAISE NOTICE
                    'Restored missing foreign key %.',
                    fk.constraint_name;

            EXCEPTION WHEN foreign_key_violation THEN
                -- Displays a warning if existing records contain
                -- references to records that no longer exist.
                -- The constraint remains NOT VALID until the
                -- existing data is corrected and validation succeeds.
                RAISE WARNING
                    'Restored foreign key % as NOT VALID: some existing rows in % refer to records that no longer exist. New rows are still checked. After fixing those rows, run: ALTER TABLE % VALIDATE CONSTRAINT %;',
                    fk.constraint_name,
                    fk.table_name,
                    fk.table_name,
                    fk.constraint_name;
            END;
        END IF;
    END LOOP;
END;
$$;


-- =====================================================================
-- 3. INDEXES
-- =====================================================================
-- Creates indexes on commonly referenced foreign key columns.
-- These indexes help improve query performance when retrieving
-- reviews by member or product and comments by review or parent.
--
-- IF NOT EXISTS prevents duplicate indexes from being created
-- when this SQL file is executed again.
-- =====================================================================

CREATE INDEX IF NOT EXISTS idx_review_member_id
    ON public.review(member_id);

CREATE INDEX IF NOT EXISTS idx_review_product_id
    ON public.review(product_id);

CREATE INDEX IF NOT EXISTS idx_comment_review_id
    ON public.comment(review_id);

CREATE INDEX IF NOT EXISTS idx_comment_parent_id
    ON public.comment(parent_comment_id);


-- =====================================================================
-- 4. REVIEW MANAGEMENT FUNCTIONS
-- =====================================================================


-- ---------------------------------------------------------------------
-- FUNCTION 1: create_review()
-- ---------------------------------------------------------------------
-- Creates a new product review for a member.
--
-- Validates that the member and product exist, the rating is a whole
-- number between 1 and 5, and the review text is not empty.
--
-- Business rule:
-- Members can only review products they have purchased through
-- a COMPLETED order. The function also distinguishes between a
-- purchase that is not yet completed and a product never purchased.
--
-- After all validations pass, the review is inserted into the table.
-- Returns a confirmation message containing the new review ID.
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
    -- Validates that a member ID is provided and that the member exists.
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.member WHERE id = p_member_id
    ) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Validates that a product ID is provided and that the product exists.
    IF p_product_id IS NULL THEN
        RAISE EXCEPTION 'Please select a product to review.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.product WHERE id = p_product_id
    ) THEN
        RAISE EXCEPTION 'Product % does not exist.', p_product_id USING ERRCODE = 'P0002';
    END IF;

    -- Ensures the rating is a whole number between 1 and 5.
    -- TRUNC checks that the submitted numeric value has no decimal part.
    IF p_rating IS NULL
       OR p_rating <> TRUNC(p_rating)
       OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Rating must be a whole number between 1 and 5.'
            USING ERRCODE = '22023';
    END IF;

    -- Prevents empty or whitespace-only review submissions.
    -- BTRIM removes spaces from both ends of the submitted text.
    IF p_review_text IS NULL OR BTRIM(p_review_text) = '' THEN
        RAISE EXCEPTION 'Review text cannot be empty.' USING ERRCODE = '22023';
    END IF;

    -- Checks whether the member purchased the product through
    -- at least one COMPLETED order.
    -- Both order and order item tables are joined to verify
    -- that the product belongs to the member's order.
    IF NOT EXISTS (
        SELECT 1
        FROM public.sale_order so
        JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
        WHERE so.member_id = p_member_id
        AND soi.product_id = p_product_id
        AND so.status = 'COMPLETED'
    ) THEN

        -- Checks whether the member purchased the product
        -- through an order that has not reached COMPLETED status.
        -- This allows a more specific error message to be returned.
        IF EXISTS (
            SELECT 1
            FROM public.sale_order so
            JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
            WHERE so.member_id = p_member_id
            AND soi.product_id = p_product_id
        ) THEN
            RAISE EXCEPTION
                'Your order for this product is not COMPLETED, so it cannot be reviewed yet.'
                USING ERRCODE = '42501';
        ELSE
            -- Rejects the review if the member has never purchased
            -- the selected product.
            RAISE EXCEPTION
                'You can only review products you have purchased.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    -- Inserts the review after all validations have passed.
    -- RETURNING retrieves the automatically generated review ID
    -- so it can be included in the confirmation message.
    INSERT INTO public.review (
        member_id,
        product_id,
        rating,
        review_text
    )
    VALUES (
        p_member_id,
        p_product_id,
        p_rating::INTEGER,
        BTRIM(p_review_text)
    )
    RETURNING id INTO v_new_id;

    RETURN FORMAT('Review %s created successfully.', v_new_id);
END;
$$;


-- ---------------------------------------------------------------------
-- FUNCTION 2: update_review()
-- ---------------------------------------------------------------------
-- Updates the rating and review text of an existing review.
--
-- Validates the submitted rating and review text before updating.
-- The function checks the review's ownership to ensure that only
-- the original author can modify their review.
--
-- FOR UPDATE locks the selected review row to prevent conflicting
-- updates or deletions while the function is executing.
--
-- The updated_at column is refreshed to record the latest modification.
-- Returns a confirmation message after a successful update.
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
    -- Validates that a member ID is provided and that the member exists.
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.member WHERE id = p_member_id
    ) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Ensures a review ID is provided before attempting the update.
    IF p_review_id IS NULL THEN
        RAISE EXCEPTION 'Review ID is required.' USING ERRCODE = '22023';
    END IF;

    -- Validates the rating and prevents empty review text.
    -- The rating must be a whole number between 1 and 5.
    IF p_rating IS NULL
       OR p_rating <> TRUNC(p_rating)
       OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Rating must be a whole number between 1 and 5.'
            USING ERRCODE = '22023';
    END IF;

    IF p_review_text IS NULL OR BTRIM(p_review_text) = '' THEN
        RAISE EXCEPTION 'Review text cannot be empty.' USING ERRCODE = '22023';
    END IF;

    -- Retrieves the review owner and locks the row against
    -- conflicting updates or deletions while the function executes.
    SELECT member_id INTO v_owner_id
    FROM public.review
    WHERE id = p_review_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review % does not exist.', p_review_id USING ERRCODE = 'P0002';
    END IF;

    -- Ensures that only the original author can update the review.
    IF v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You are not authorised to update this review.'
            USING ERRCODE = '42501';
    END IF;

    -- Updates the rating and review text.
    -- NOW() refreshes updated_at to record when the review was modified.
    UPDATE public.review
    SET rating      = p_rating::INTEGER,
        review_text = BTRIM(p_review_text),
        updated_at  = NOW()
    WHERE id = p_review_id;

    RETURN FORMAT('Review %s updated successfully.', p_review_id);
END;
$$;


-- ---------------------------------------------------------------------
-- FUNCTION 3: delete_review()
-- ---------------------------------------------------------------------
-- Deletes an existing review written by the specified member.
--
-- Checks that the review exists and that the requesting member is
-- its original author before allowing deletion.
--
-- Counts all comments associated with the review before deleting it.
-- ON DELETE CASCADE automatically removes the associated comments
-- and nested replies when the review is deleted.
--
-- Returns a confirmation message with the number of deleted comments.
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
    -- Validates that a member ID is provided and that the member exists.
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.member WHERE id = p_member_id
    ) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Ensures a review ID is provided before attempting deletion.
    IF p_review_id IS NULL THEN
        RAISE EXCEPTION 'Review ID is required.' USING ERRCODE = '22023';
    END IF;

    -- Retrieves the review owner and locks the row against
    -- conflicting updates or deletions while the function executes.
    SELECT member_id INTO v_owner_id
    FROM public.review
    WHERE id = p_review_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review % does not exist.', p_review_id USING ERRCODE = 'P0002';
    END IF;

    -- Ensures that only the original author can delete the review.
    IF v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You are not authorised to delete this review.'
            USING ERRCODE = '42501';
    END IF;

    -- Counts all comments and nested replies associated with the review.
    -- This count is saved before deletion for the confirmation message.
    SELECT COUNT(*) INTO v_comment_count
    FROM public.comment
    WHERE review_id = p_review_id;

    -- Deletes the review. ON DELETE CASCADE automatically removes
    -- all comments associated with the review.
    DELETE FROM public.review
    WHERE id = p_review_id;

    RETURN FORMAT(
        'Review %s deleted successfully, along with %s associated comment(s).',
        p_review_id,
        v_comment_count
    );
END;
$$;


-- ---------------------------------------------------------------------
-- FUNCTION 4: get_reviews()
-- ---------------------------------------------------------------------
-- Retrieves all reviews written by a specified member.
--
-- Joins the review and product tables to return the product name
-- together with the review details, rating and timestamps.
--
-- Results are sorted by updated_at in descending order so that
-- the most recently updated reviews appear first.
-- Review ID is used as a secondary sort when timestamps are equal.
--
-- Returns an empty result set when the member has no reviews.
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
    -- Validates that a member ID is provided and that the member exists.
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.member m WHERE m.id = p_member_id
    ) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Retrieves the member's reviews together with their product names.
    -- The JOIN connects each review to the corresponding product.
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

    -- Displays the most recently updated reviews first.
    -- Review ID provides a consistent secondary sorting order.
    ORDER BY r.updated_at DESC, r.id DESC;
END;
$$;


-- ---------------------------------------------------------------------
-- FUNCTION 5: get_reviewable_products()
-- ---------------------------------------------------------------------
-- Retrieves products that a member is eligible to review.
--
-- Joins sale_order, sale_order_item and product to identify products
-- purchased through the member's COMPLETED orders.
--
-- DISTINCT ensures that a product purchased in multiple orders
-- appears only once in the results.
--
-- Results are sorted alphabetically by product name and are used
-- to display eligible products in the create-review form.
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
    -- Validates that a member ID is provided and that the member exists.
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'Member ID is required.' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.member m WHERE m.id = p_member_id
    ) THEN
        RAISE EXCEPTION 'Member % does not exist.', p_member_id USING ERRCODE = 'P0002';
    END IF;

    -- Retrieves unique products purchased through COMPLETED orders.
    -- DISTINCT prevents the same product from appearing multiple times
    -- if the member purchased it in more than one completed order.
    RETURN QUERY
    SELECT DISTINCT
           p.id,
           p.name::VARCHAR
    FROM public.sale_order so
    JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
    JOIN public.product p ON p.id = soi.product_id
    WHERE so.member_id = p_member_id
    AND so.status = 'COMPLETED'

    -- Sorts the eligible products alphabetically by product name.
    ORDER BY p.name::VARCHAR ASC;
END;
$$;
