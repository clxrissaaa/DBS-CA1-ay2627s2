const reviewModel = require("../models/reviewModel"); // model functions that call the DB functions

// Turns a database error into an HTTP response.
// The database decides WHAT is wrong (via the error code); this only picks the HTTP status
// and passes the database's message on to the page.
const handleDbError = (err, res) => {
  switch (err.code) {
    case "22023": // invalid_parameter_value (raised by our functions)
    case "23514": // check_violation (table CHECK constraint)
      return res.status(400).json({ success: false, message: err.message }); // 400 = bad input
    case "22P02": // invalid_text_representation, e.g. "abc" sent for a number
    case "22003": // numeric_value_out_of_range, e.g. an ID too large for INTEGER
      return res.status(400).json({ success: false, message: "Invalid input. Please check the values entered." });
    case "P0002": // no_data_found (member / product / review does not exist)
      return res.status(404).json({ success: false, message: err.message }); // 404 = not found
    case "42501": // insufficient_privilege (not owner / not eligible to review)
      return res.status(403).json({ success: false, message: err.message }); // 403 = not allowed
    default:
      console.error(err); // unexpected error: log details for the developer only
      return res.status(500).json({ success: false, message: "Server error." }); // hide details from the user
  }
};

// The member ID always comes from the verified JWT (req.user.id), never from the request body.
// req.user is set by the verifyToken middleware, so a user cannot pretend to be another member.

// POST /api/review/create
const createReview = async (req, res) => {
  const { productId, rating, reviewText } = req.body; // values sent from the create form
  try {
    const message = await reviewModel.createReview(req.user.id, productId, rating, reviewText);
    res.status(201).json({ success: true, message }); // 201 = created
  } catch (err) {
    handleDbError(err, res); // e.g. "You can only review products you have purchased."
  }
};

// GET /api/review/retrieve/all
const getReviews = async (req, res) => {
  try {
    const reviews = await reviewModel.getReviews(req.user.id); // only the logged-in member's reviews
    res.json({ success: true, reviews }); // send the list to the page
  } catch (err) {
    handleDbError(err, res);
  }
};

// PUT /api/review/update
const updateReview = async (req, res) => {
  const { reviewId, rating, reviewText } = req.body; // values sent from the update form
  try {
    const message = await reviewModel.updateReview(req.user.id, reviewId, rating, reviewText);
    res.json({ success: true, message }); // 200 = OK
  } catch (err) {
    handleDbError(err, res); // e.g. 403 "You are not authorised to update this review."
  }
};

// DELETE /api/review/delete
const deleteReview = async (req, res) => {
  const { reviewId } = req.body; // the review to delete
  try {
    const message = await reviewModel.deleteReview(req.user.id, reviewId);
    res.json({ success: true, message }); // message includes how many comments were also deleted
  } catch (err) {
    handleDbError(err, res); // e.g. 404 "Review 99 does not exist."
  }
};

// GET /api/review/reviewable-products (fills the dropdown on the create page)
const getReviewableProducts = async (req, res) => {
  try {
    const products = await reviewModel.getReviewableProducts(req.user.id); // products from COMPLETED orders
    res.json({ success: true, products });
  } catch (err) {
    handleDbError(err, res);
  }
};

// Export the functions so routes/reviews.js can use them
module.exports = { createReview, getReviews, updateReview, deleteReview, getReviewableProducts };
