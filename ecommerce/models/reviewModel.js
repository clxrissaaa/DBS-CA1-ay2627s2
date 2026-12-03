
const { query } = require("../config/database"); // query() sends SQL to PostgreSQL

// create_review() returns a text message, e.g. "Review 7 created successfully."
const createReview = async (memberId, productId, rating, reviewText) => {
  const result = await query(
    "SELECT public.create_review($1, $2, $3, $4) AS message", // call the DB function; name the result column "message"
    [memberId, productId, rating, reviewText]                  // values for $1, $2, $3, $4 (in order)
  );
  return result.rows[0].message; // one row comes back -> return its message text
};

// get_reviews() returns a table, so we SELECT * FROM it and return all rows (one per review).
const getReviews = async (memberId) => {
  const result = await query(
    "SELECT * FROM public.get_reviews($1)", // treat the function like a table
    [memberId]                              // $1 = logged-in member
  );
  return result.rows; // array of reviews (empty array if the member has none)
};

// update_review() also checks the member owns the review before changing it.
const updateReview = async (memberId, reviewId, rating, reviewText) => {
  const result = await query(
    "SELECT public.update_review($1, $2, $3, $4) AS message", // call the DB function
    [memberId, reviewId, rating, reviewText]                   // $1 member, $2 review, $3 rating, $4 text
  );
  return result.rows[0].message; // e.g. "Review 1 updated successfully."
};

// delete_review() checks ownership; the review's comments are deleted by ON DELETE CASCADE.
const deleteReview = async (memberId, reviewId) => {
  const result = await query(
    "SELECT public.delete_review($1, $2) AS message", // call the DB function
    [memberId, reviewId]                               // $1 member, $2 review to delete
  );
  return result.rows[0].message; // e.g. "Review 5 deleted successfully, along with 0 associated comment(s)."
};

// Products from the member's COMPLETED orders, used for the dropdown on the create page.
const getReviewableProducts = async (memberId) => {
  const result = await query(
    "SELECT * FROM public.get_reviewable_products($1)", // returns product_id + product_name rows
    [memberId]                                          // $1 = logged-in member
  );
  return result.rows; // array of { productId, productName } (keys turned to camelCase by database.js)
};

// Export the functions so the controller can use them
module.exports = { createReview, getReviews, updateReview, deleteReview, getReviewableProducts };
