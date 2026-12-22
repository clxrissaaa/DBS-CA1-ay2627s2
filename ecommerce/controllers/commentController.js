const commentModel = require("../models/commentModel"); // model functions that call the DB functions

// Turns a database error into an HTTP response (same pattern as reviewController.js).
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
    case "P0002": // no_data_found (member / review / comment does not exist)
      return res.status(404).json({ success: false, message: err.message }); // 404 = not found
    case "42501": // insufficient_privilege (not owner / own review / own reply)
      return res.status(403).json({ success: false, message: err.message }); // 403 = not allowed
    default:
      console.error(err); // unexpected error: log details for the developer only
      return res.status(500).json({ success: false, message: "Server error." }); // hide details from the user
  }
};

// The member ID always comes from the verified JWT (req.user.id), never from the request body.
// req.user is set by the verifyToken middleware, so a user cannot pretend to be another member.

// POST /api/comment/create
// Body: { reviewId, commentText, parentCommentId }  (parentCommentId omitted/null = top-level comment)
const createComment = async (req, res) => {
  const { reviewId, commentText, parentCommentId } = req.body; // values sent from the comment form
  try {
    const message = await commentModel.createComment(
      req.user.id,
      reviewId,
      commentText,
      parentCommentId ?? null // not sent -> null -> top-level comment
    );
    res.status(201).json({ success: true, message }); // 201 = created
  } catch (err) {
    handleDbError(err, res); // e.g. 403 "You cannot comment on your own review..."
  }
};

// GET /api/comment/retrieve?reviewId=3
const getComments = async (req, res) => {
  const { reviewId } = req.query; // from the URL, e.g. ?reviewId=3
  try {
    const comments = await commentModel.getComments(reviewId ?? null);
    res.json({ success: true, comments }); // thread order; use depth / parentCommentId to nest
  } catch (err) {
    handleDbError(err, res); // e.g. 404 "Review 99 does not exist."
  }
};

// DELETE /api/comment/delete
// Body: { commentId }
const deleteComment = async (req, res) => {
  const { commentId } = req.body; // the comment to delete
  try {
    const message = await commentModel.deleteComment(req.user.id, commentId ?? null);
    res.json({ success: true, message }); // message includes how many replies were also deleted
  } catch (err) {
    handleDbError(err, res); // e.g. 403 "You are not authorised to delete this comment."
  }
};

// Export the functions so routes/comments.js can use them
module.exports = { createComment, getComments, deleteComment };
