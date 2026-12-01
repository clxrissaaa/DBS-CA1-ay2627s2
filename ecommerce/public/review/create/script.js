// Create review page: POST /api/review/create
// Eligibility, rating and text rules are enforced by create_review() in the
// database; this page only sends the values and displays the returned message.

document.addEventListener("DOMContentLoaded", () => {
  if (!requireLogin()) return;
  loadReviewableProducts();
  document.getElementById("createReviewForm").addEventListener("submit", createReview);
});

// Fills the product dropdown from GET /api/review/reviewable-products and
// preselects the product chosen on the products page (if any).
async function loadReviewableProducts() {
  const select = document.getElementById("productId");
  const selectedId = localStorage.getItem("selectedProductId");
  const selectedName = localStorage.getItem("selectedProductName");
  // Use the Products page choice for this visit only, so it cannot carry over to a later visit.
  localStorage.removeItem("selectedProductId");
  localStorage.removeItem("selectedProductName");

  try {
    const data = await apiRequest("GET", "/api/review/reviewable-products");
    if (!data.success) {
      showMessage(data.message, "error");
      return;
    }

    select.innerHTML = `<option value="">-- Select a product --</option>` +
      data.products.map((p) =>
        `<option value="${p.productId}">${escapeHtml(p.productName)}</option>`).join("");

    if (selectedId) {
      // If the product chosen on the products page is not in the list, it is
      // still added so the database can return the exact reason when submitted.
      if (!data.products.some((p) => String(p.productId) === selectedId)) {
        select.insertAdjacentHTML("beforeend",
          `<option value="${escapeHtml(selectedId)}">${escapeHtml(selectedName || "Product " + selectedId)}</option>`);
      }
      select.value = selectedId;
    }

    if (data.products.length === 0 && !selectedId) {
      showMessage("You have no products from COMPLETED orders to review yet.", "info");
    }
  } catch (err) {
    if (err.message !== "Session expired") showMessage("Failed to load your products. Please try again.", "error");
  }
}

async function createReview(e) {
  e.preventDefault();
  const submitBtn = document.getElementById("submitBtn");
  const productId = document.getElementById("productId").value;
  const rating = document.getElementById("rating").value;
  const reviewText = document.getElementById("reviewText").value;

  hideMessage();
  submitBtn.disabled = true;
  submitBtn.textContent = "Submitting...";

  try {
    const data = await apiRequest("POST", "/api/review/create", {
      productId: productId || null,
      rating: rating || null,
      reviewText,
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
  submitBtn.textContent = "Submit Review";
}
