const reviewModel = require("../models/reviewModel");

const handleDbError = (err, res) => {
  switch (err.code) {
    case "22023": // invalid_parameter_value (raised by our functions)
    case "23514": // check_violation (table CHECK constraint)
      return res.status(400).json({ success: false, message: err.message });
    case "22P02": // invalid_text_representation, e.g. "abc" sent for a number
    case "22003": // numeric_value_out_of_range, e.g. an ID too large for INTEGER
      return res.status(400).json({ success: false, message: "Invalid input. Please check the values entered." });
    case "P0002": // no_data_found (member / product / review does not exist)
      return res.status(404).json({ success: false, message: err.message });
    case "42501": // insufficient_privilege (not owner / not eligible to review)
      return res.status(403).json({ success: false, message: err.message });
    default:
      console.error(err);
      return res.status(500).json({ success: false, message: "Server error." });
  }
};

// The member ID always comes from the verified JWT (req.user.id), never from the request body.

const createReview = async (req, res) => {
  const { productId, rating, reviewText } = req.body;
  try {
    const message = await reviewModel.createReview(req.user.id, productId, rating, reviewText);
    res.status(201).json({ success: true, message });
  } catch (err) {
    handleDbError(err, res);
  }
};

const getReviews = async (req, res) => {
  try {
    const reviews = await reviewModel.getReviews(req.user.id);
    res.json({ success: true, reviews });
  } catch (err) {
    handleDbError(err, res);
  }
};

const updateReview = async (req, res) => {
  const { reviewId, rating, reviewText } = req.body;
  try {
    const message = await reviewModel.updateReview(req.user.id, reviewId, rating, reviewText);
    res.json({ success: true, message });
  } catch (err) {
    handleDbError(err, res);
  }
};

const deleteReview = async (req, res) => {
  const { reviewId } = req.body;
  try {
    const message = await reviewModel.deleteReview(req.user.id, reviewId);
    res.json({ success: true, message });
  } catch (err) {
    handleDbError(err, res);
  }
};

const getReviewableProducts = async (req, res) => {
  try {
    const products = await reviewModel.getReviewableProducts(req.user.id);
    res.json({ success: true, products });
  } catch (err) {
    handleDbError(err, res);
  }
};

module.exports = { createReview, getReviews, updateReview, deleteReview, getReviewableProducts };
