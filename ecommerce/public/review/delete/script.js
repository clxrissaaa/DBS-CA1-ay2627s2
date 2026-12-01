// Delete review page: /review/delete?reviewId=N -> DELETE /api/review/delete
// Ownership is enforced by delete_review() in the database; its comments are
// removed automatically by the ON DELETE CASCADE foreign key.

let currentReviewId = null;

document.addEventListener("DOMContentLoaded", () => {
  if (!requireLogin()) return;
  loadReview();
  document.getElementById("deleteBtn").addEventListener("click", deleteReview);
});

// Shows the selected review so the member can check it before deleting.
async function loadReview() {
  currentReviewId = getReviewIdFromUrl();
  if (!currentReviewId) {
    showMessage("No review selected. Please choose a review from My Reviews.", "error");
    return;
  }
  try {
    const review = await loadOwnReview(currentReviewId);
    if (!review) {
      showMessage(`Review ${currentReviewId} was not found among your reviews.`, "error");
      return;
    }
    document.getElementById("reviewDetails").innerHTML = `
      <div class="review-card-header">
        <div>
          <div class="review-id">Review #${review.reviewId}</div>
          <div class="review-product">${escapeHtml(review.productName)}</div>
        </div>
        <div class="review-stars" title="${review.rating} out of 5">
          ${renderStars(review.rating)}<span class="rating-number">${review.rating}/5</span>
        </div>
      </div>
      <div class="review-text">${escapeHtml(review.reviewText)}</div>
      <div class="review-meta">
        <span>🕒 Created: ${formatDate(review.createdAt)}</span>
        <span>✏️ Last updated: ${formatDate(review.updatedAt)}</span>
      </div>`;
    document.getElementById("deleteSection").classList.remove("hidden");
  } catch (err) {
    if (err.message !== "Session expired") showMessage(err.message || "Failed to load the review.", "error");
  }
}

async function deleteReview() {
  const confirmed = window.confirm(
    `Are you sure you want to delete review #${currentReviewId}?\n\n` +
    "This will also delete all comments on this review. This cannot be undone."
  );
  if (!confirmed) return;

  const deleteBtn = document.getElementById("deleteBtn");
  hideMessage();
  deleteBtn.disabled = true;
  deleteBtn.textContent = "Deleting...";

  try {
    const data = await apiRequest("DELETE", "/api/review/delete", { reviewId: currentReviewId });
    if (data.success) {
      setFlashMessage(data.message);
      window.location.href = "/review/retrieve/all";
      return;
    }
    showMessage(data.message, "error");
  } catch (err) {
    if (err.message !== "Session expired") showMessage("Cannot connect to server. Please try again.", "error");
  }
  deleteBtn.disabled = false;
  deleteBtn.textContent = "Delete Review";
}
