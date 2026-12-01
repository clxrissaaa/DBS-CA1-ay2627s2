const { query } = require("../config/database");


const createReview = async (memberId, productId, rating, reviewText) => {
  const result = await query(
    "SELECT public.create_review($1, $2, $3, $4) AS message",
    [memberId, productId, rating, reviewText]
  );
  return result.rows[0].message;
};

const getReviews = async (memberId) => {
  const result = await query("SELECT * FROM public.get_reviews($1)", [memberId]);
  return result.rows;
};

const updateReview = async (memberId, reviewId, rating, reviewText) => {
  const result = await query(
    "SELECT public.update_review($1, $2, $3, $4) AS message",
    [memberId, reviewId, rating, reviewText]
  );
  return result.rows[0].message;
};

const deleteReview = async (memberId, reviewId) => {
  const result = await query(
    "SELECT public.delete_review($1, $2) AS message",
    [memberId, reviewId]
  );
  return result.rows[0].message;
};

const getReviewableProducts = async (memberId) => {
  const result = await query("SELECT * FROM public.get_reviewable_products($1)", [memberId]);
  return result.rows;
};

module.exports = { createReview, getReviews, updateReview, deleteReview, getReviewableProducts };
