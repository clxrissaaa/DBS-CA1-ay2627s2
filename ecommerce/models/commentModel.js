const { query } = require("../config/database"); // query() sends SQL to PostgreSQL

// create_comment() returns a text message, e.g. "Comment 7 created successfully."
// parentCommentId is null for a top-level comment, or the ID of the comment being replied to.
const createComment = async (memberId, reviewId, commentText, parentCommentId) => {
  const result = await query(
    "SELECT public.create_comment($1, $2, $3, $4) AS message", // call the DB function; name the result column "message"
    [memberId, reviewId, commentText, parentCommentId]          // $1 member, $2 review, $3 text, $4 parent (or null)
  );
  return result.rows[0].message; // one row comes back -> return its message text
};

// get_comments() returns a table, so we SELECT * FROM it and return all rows (one per comment).
// Rows are already in thread order: each comment is followed by its replies.
const getComments = async (reviewId) => {
  const result = await query(
    "SELECT * FROM public.get_comments($1)", // treat the function like a table
    [reviewId]                               // $1 = review whose comments we want
  );
  return result.rows; // array of comments (empty array if the review has none)
};

// delete_comment() checks ownership; replies underneath are deleted by ON DELETE CASCADE.
const deleteComment = async (memberId, commentId) => {
  const result = await query(
    "SELECT public.delete_comment($1, $2) AS message", // call the DB function
    [memberId, commentId]                               // $1 member, $2 comment to delete
  );
  return result.rows[0].message; // e.g. "Comment 6 deleted successfully, along with 4 associated reply(ies)."
};

// Export the functions so the controller can use them
module.exports = { createComment, getComments, deleteComment };
