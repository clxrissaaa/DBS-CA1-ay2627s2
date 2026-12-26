-- =====================================================================
-- ST0525 DBS CA1 - Feature 2: Comment Management
-- ---------------------------------------------------------------------
-- Run AFTER CreateDbTable.sql, SeedData.sql and ReviewFeature.sql
-- (the comment table is created in ReviewFeature.sql).
--
--   * Functions use CREATE OR REPLACE (only the code is replaced).
--   * No tables are created or modified here.
--
-- Error handling convention (same as ReviewFeature.sql):
--   SQLSTATE 22023 (invalid_parameter_value) -> invalid input       (HTTP 400)
--   SQLSTATE P0002 (no_data_found)           -> record not found    (HTTP 404)
--   SQLSTATE 42501 (insufficient_privilege)  -> not allowed         (HTTP 403)
-- =====================================================================


-- =====================================================================
-- 1. FUNCTIONS
-- =====================================================================

-- ---------------------------------------------------------------------
-- create_comment(member_id, review_id, comment_text, parent_comment_id) -> TEXT
-- Adds a comment to a review, or a reply to an existing comment.
--   * parent_comment_id NULL     -> top-level comment on the review
--   * parent_comment_id not NULL -> reply to that comment (same review only)
-- Rules:
--   * A review author cannot post a top-level comment on their own review.
--   * A review author can only reply to comments written by OTHER members.
-- Examples:
--   SELECT create_comment(2, 3, 'Is it dishwasher safe?');        -- comment
--   SELECT create_comment(4, 3, 'Yes, top rack only.', 6);        -- reply to comment 6
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_comment(
    p_member_id         INTEGER,
    p_review_id         INTEGER,
    p_comment_text      TEXT,
    p_parent_comment_id INTEGER DEFAULT NULL
)
RETURNS TEXT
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


-- ---------------------------------------------------------------------
-- get_comments(review_id) -> TABLE
-- Returns every comment on the review, including replies at any depth,
-- in display (thread) order: each comment is followed by its replies,
-- oldest first at every level.
--   depth = 0 for a top-level comment, 1 for a reply, 2 for a reply to a reply, ...
-- The frontend can indent by depth, or rebuild the tree from parent_comment_id.
-- Returns zero rows if the review has no comments.
-- Example: SELECT * FROM get_comments(3);
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_comments(
    p_review_id INTEGER
)
RETURNS TABLE (
    comment_id        INTEGER,
    review_id         INTEGER,
    parent_comment_id INTEGER,
    member_id         INTEGER,
    member_username   VARCHAR,
    comment_text      TEXT,
    created_at        TIMESTAMP WITHOUT TIME ZONE,
    depth             INTEGER
)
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


-- ---------------------------------------------------------------------
-- delete_comment(member_id, comment_id) -> TEXT
-- Deletes a comment written by the member. All replies underneath it
-- (at every level) are removed automatically by the ON DELETE CASCADE
-- foreign key fk_comment_parent.
-- Example: SELECT delete_comment(7, 6);
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.delete_comment(
    p_member_id  INTEGER,
    p_comment_id INTEGER
)
RETURNS TEXT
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
