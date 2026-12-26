-- =====================================================================
-- ST0525 DBS CA1 - Feature 1: Review & Comment sample data
-- ---------------------------------------------------------------------
-- Run AFTER CreateDbTable.sql, SeedData.sql and ReviewFeature.sql.
--
-- Safe to run repeatedly: ON CONFLICT (id) DO NOTHING skips rows that
-- already exist, so no duplicates are created and existing data is kept.
-- If a sample row was deleted during testing, re-running restores it.
--
-- Every sample review matches a real COMPLETED purchase in SeedData.sql:
--   review 1: member 2, product 1  (order 1)
--   review 2: member 3, product 2  (order 2)
--   review 3: member 4, product 3  (order 3)
--   review 4: member 5, product 4  (order 4)
--   review 5: member 2, product 5  (order 1)
--   review 6: member 3, product 2  (order 15) - 2nd review of same product
-- =====================================================================


-- =====================================================================
-- 1. REVIEWS
-- =====================================================================
INSERT INTO public.review (id, member_id, product_id, rating, review_text, created_at, updated_at)
VALUES
(1, 2, 1, 5, 'Excellent bottle! Very sturdy and keeps water cold all day.', '2025-01-20 10:00:00', '2025-01-20 10:00:00'),
(2, 3, 2, 4, 'Great insulation. The wide mouth makes it easy to clean.',    '2025-01-25 14:00:00', '2025-01-25 14:00:00'),
(3, 4, 3, 5, 'Perfect for hiking. The carabiner clip is very handy.',       '2025-01-28 09:00:00', '2025-01-28 09:00:00'),
(4, 5, 4, 3, 'Decent bottle but the lid feels a bit flimsy.',                '2025-02-01 11:00:00', '2025-02-01 11:00:00'),
(5, 2, 5, 4, 'Love the flip-top straw. Very convenient at the gym.',         '2025-03-15 10:00:00', '2025-03-15 10:00:00'),
(6, 3, 2, 5, 'Bought a second one. Absolutely worth the price.',             '2025-03-20 13:00:00', '2025-03-20 13:00:00')
ON CONFLICT (id) DO NOTHING;

-- =====================================================================
-- 2. COMMENTS
-- Review 1 has 3 (incl. 1 reply), review 2 has 2 (incl. 1 reply), review 3 has 1.
-- =====================================================================
INSERT INTO public.comment (id, review_id, member_id, parent_comment_id, comment_text, created_at)
VALUES
(1, 1, 3, NULL, 'I agree! I have the same bottle and it is fantastic.',     '2025-01-21 09:00:00'),
(2, 1, 4, NULL, 'How long does it actually keep drinks cold?',              '2025-01-21 10:30:00'),
(3, 1, 5, 2,    'In my experience, about 20 hours in Singapore weather!',   '2025-01-21 11:00:00'),
(4, 2, 2, NULL, 'Does it fit in a standard bag bottle pocket?',             '2025-01-26 08:00:00'),
(5, 2, 6, 4,    'Yes it does, I use it with my backpack daily.',            '2025-01-26 09:30:00'),
(6, 3, 7, NULL, 'Great review! Is the carabiner clip sold separately?',     '2025-01-29 10:00:00')
ON CONFLICT (id) DO NOTHING;

-- =====================================================================
-- 3. SEQUENCES
-- Move the sequences past the highest id so new rows never clash with seed ids.
-- If a table is empty, the sequence is reset so the next id is 1.
-- =====================================================================
SELECT setval(pg_get_serial_sequence('public.review',  'id'),
              COALESCE((SELECT MAX(id) FROM public.review), 1),
              (SELECT MAX(id) FROM public.review) IS NOT NULL);
SELECT setval(pg_get_serial_sequence('public.comment', 'id'),
              COALESCE((SELECT MAX(id) FROM public.comment), 1),
              (SELECT MAX(id) FROM public.comment) IS NOT NULL);
