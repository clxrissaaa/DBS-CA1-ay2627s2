// My Reviews page: GET /api/review/retrieve/all
// Lists all reviews written by the logged-in member (get_reviews in the database).

document.addEventListener("DOMContentLoaded", () => {
  if (!requireLogin()) return;
  showFlashMessage(); // e.g. "Review 3 deleted successfully..." from the delete page
  loadReviews();
});

async function loadReviews() {
  try {
    const data = await apiRequest("GET", "/api/review/retrieve/all");
    if (!data.success) {
      document.getElementById("reviewList").innerHTML = "";
      document.getElementById("reviewCount").textContent = "";
      showMessage(data.message, "error");
      return;
    }
    renderReviews(data.reviews);
  } catch (err) {
    if (err.message !== "Session expired") {
      document.getElementById("reviewList").innerHTML = "";
      showMessage("Failed to load reviews. Please try again.", "error");
    }
  }
}

function renderReviews(reviews) {
  const list = document.getElementById("reviewList");
  document.getElementById("reviewCount").textContent =
    `You have written ${reviews.length} review${reviews.length !== 1 ? "s" : ""}`;

  if (reviews.length === 0) {
    list.innerHTML = `
      <div class="empty-state">
        <div class="empty-state-icon">📝</div>
        <h3>You haven't written any reviews yet</h3>
        <p>Share your thoughts on products from your completed orders.</p>
        <a href="/review/create" class="btn btn-primary">Write your first review</a>
      </div>`;
    return;
  }

  // All user-entered text is escaped before being inserted as HTML.
  list.innerHTML = reviews.map((r) => `
    <div class="review-card">
      <div class="review-card-header">
        <div>
          <div class="review-id">Review #${r.reviewId}</div>
          <div class="review-product">${escapeHtml(r.productName)}</div>
        </div>
        <div class="review-stars" title="${r.rating} out of 5">
          ${renderStars(r.rating)}<span class="rating-number">${r.rating}/5</span>
        </div>
      </div>
      <div class="review-text">${escapeHtml(r.reviewText)}</div>
      <div class="review-meta">
        <span>🕒 Created: ${formatDate(r.createdAt)}</span>
        <span>✏️ Last updated: ${formatDate(r.updatedAt)}</span>
      </div>
      <div class="review-actions">
        <a href="/review/update?reviewId=${r.reviewId}" class="btn btn-secondary btn-sm">Update</a>
        <a href="/review/delete?reviewId=${r.reviewId}" class="btn btn-danger btn-sm">Delete</a>
      </div>
    </div>`).join("");
}
