// Update review page: /review/update?reviewId=N -> PUT /api/review/update
// Ownership and input rules are enforced by update_review() in the database.
// Only rating and review text are sent; the product and author cannot change.

let currentReviewId = null;

document.addEventListener("DOMContentLoaded", () => {
  if (!requireLogin()) return;
  loadReview();
  document.getElementById("updateReviewForm").addEventListener("submit", updateReview);
});

// Shows the selected review's current values (looked up among the member's own reviews).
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
    document.getElementById("reviewIdDisplay").textContent = `#${review.reviewId}`;
    document.getElementById("productName").textContent = review.productName;
    document.getElementById("rating").value = String(review.rating);
    document.getElementById("reviewText").value = review.reviewText;
    document.getElementById("lastUpdated").textContent =
      `Created ${formatDate(review.createdAt)} · Last updated ${formatDate(review.updatedAt)}`;
    document.getElementById("updateCard").classList.remove("hidden");
  } catch (err) {
    if (err.message !== "Session expired") showMessage(err.message || "Failed to load the review.", "error");
  }
}

async function updateReview(e) {
  e.preventDefault();
  const submitBtn = document.getElementById("submitBtn");
  hideMessage();
  submitBtn.disabled = true;
  submitBtn.textContent = "Saving...";

  try {
    const data = await apiRequest("PUT", "/api/review/update", {
      reviewId: currentReviewId,
      rating: document.getElementById("rating").value || null,
      reviewText: document.getElementById("reviewText").value,
    });

    if (data.success) {
      showMessage(`${data.message} Redirecting to My Reviews...`, "success");
      setFlashMessage(data.message);
      setTimeout(() => { window.location.href = "/review/retrieve/all"; }, 1500);
      return;
    }
    showMessage(data.message, "error");
  } catch (err) {
    if (err.message !== "Session expired") showMessage("Cannot connect to server. Please try again.", "error");
  }
  submitBtn.disabled = false;
  submitBtn.textContent = "Save Changes";
}
