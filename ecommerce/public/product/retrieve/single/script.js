// Retrieve Single Product page: /product/retrieve/single/?productId=N
//   GET    /api/product/retrieve/:id          -> product details + its reviews
//   GET    /api/comment/retrieve?reviewId=N   -> get_comments()   (thread order + depth)
//   POST   /api/comment/create                -> create_comment() (comment or reply)
//   DELETE /api/comment/delete                -> delete_comment() (replies cascade)
//
// All comment rules (who may comment, reply or delete) are enforced by the database
// functions, using the member ID from the login token on the server. This page only
// hides buttons that would certainly be rejected and shows the database's messages.

let currentUser = { id: null, username: null }; // from the login token (display only)
const threads = {}; // reviewId -> last loaded comments (used for the delete confirmation)

document.addEventListener("DOMContentLoaded", () => {
  const token = requireLogin();
  if (!token) return;
  currentUser = readTokenUser(token);

  const list = document.getElementById("reviewList");
  list.addEventListener("click", handleThreadClick);   // Reply / Delete / Cancel buttons
  list.addEventListener("submit", handleCommentSubmit); // comment and reply forms

  loadProduct();
});

// The login token's payload holds { id, username, role }. It is only used to decide which
// buttons to show; the server verifies the token and uses its own copy of the member ID.
function readTokenUser(token) {
  try {
    const payload = JSON.parse(atob(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")));
    return { id: payload.id, username: payload.username };
  } catch (err) {
    return { id: localStorage.getItem("memberId"), username: localStorage.getItem("username") };
  }
}

function getProductIdFromUrl() {
  return new URLSearchParams(window.location.search).get("productId");
}

// ---------------------------------------------------------------------
// Product + reviews
// ---------------------------------------------------------------------
async function loadProduct() {
  const productId = getProductIdFromUrl();
  const loading = document.getElementById("pageLoading");

  // Only checks that the link contains an ID at all; it is not a business rule.
  if (!productId || !/^\d+$/.test(productId)) {
    loading.classList.add("hidden");
    showMessage("No valid product selected. Please choose a product from the products page.", "error");
    return;
  }

  try {
    const data = await apiRequest("GET", `/api/product/retrieve/${productId}`);
    loading.classList.add("hidden");
    if (!data.success) {
      showMessage(data.message || "Failed to load the product.", "error");
      return;
    }
    renderProduct(data.product);
    renderReviews(data.reviews);
    // Load every review's comment thread at the same time
    await Promise.all(data.reviews.map((r) => loadThread(r.id)));
  } catch (err) {
    loading.classList.add("hidden");
    if (err.message !== "Session expired") showMessage("Cannot connect to server. Please try again.", "error");
  }
}

function renderProduct(p) {
  document.title = `${p.name} – HydroMax Shop`;
  const section = document.getElementById("productDetail");
  section.innerHTML = `
    <div class="product-detail-image">🍶</div>
    <div class="product-detail-body">
      <span class="product-detail-type">${escapeHtml(p.productType || "Bottle")}</span>
      <h2 class="product-detail-name">${escapeHtml(p.name)}</h2>
      <p class="product-detail-description">${escapeHtml(p.description || "No description available.")}</p>
      <dl class="product-detail-grid">
        <div><dt>Unit Price</dt><dd>S$${Number(p.unitPrice).toFixed(2)}</dd></div>
        <div><dt>Country</dt><dd>${escapeHtml(p.country || "N/A")}</dd></div>
        <div><dt>Product Type</dt><dd>${escapeHtml(p.productType || "N/A")}</dd></div>
        <div><dt>In Stock</dt><dd>${escapeHtml(p.stockQuantity)}</dd></div>
        <div><dt>Manufactured On</dt><dd>${formatDate(p.manufacturedOn)}</dd></div>
      </dl>
    </div>`;
  section.classList.remove("hidden");
}

function renderReviews(reviews) {
  document.getElementById("reviewSection").classList.remove("hidden");
  document.getElementById("reviewCount").textContent =
    `${reviews.length} review${reviews.length !== 1 ? "s" : ""}`;

  const list = document.getElementById("reviewList");
  if (reviews.length === 0) {
    list.innerHTML = `
      <div class="empty-state">
        <div class="empty-state-icon">📝</div>
        <h3>No reviews for this product yet</h3>
        <p>Bought this product in a completed order? Be the first to review it.</p>
        <a href="/review/create" class="btn btn-primary">Write a Review</a>
      </div>`;
    return;
  }

  list.innerHTML = reviews.map((r) => {
    const isMine = r.memberUsername === currentUser.username;
    return `
      <article class="review-card product-review" id="review-${r.id}"
               data-review-id="${r.id}" data-review-author="${escapeHtml(r.memberUsername)}">
        <div class="review-card-header">
          <div>
            <div class="review-id">Review #${r.id}</div>
            <div class="review-product">
              Member Username: ${escapeHtml(r.memberUsername)}
              ${isMine ? '<span class="badge badge-you">Your review</span>' : ""}
            </div>
          </div>
          <div class="review-stars" title="${r.rating} out of 5">
            ${renderStars(r.rating)}<span class="rating-number">${r.rating}/5</span>
          </div>
        </div>
        <div class="review-text">${escapeHtml(r.reviewText)}</div>
        <div class="review-meta"><span>✏️ Last Updated: ${formatDate(r.updatedAt)}</span></div>

        <!-- Comment thread for this review -->
        <div class="comment-section">
          <div class="comment-section-title">💬 Comments <span class="comment-count" id="count-${r.id}"></span></div>
          <div class="message hidden thread-message" id="msg-${r.id}"></div>
          <div class="comment-thread" id="thread-${r.id}"><div class="comment-loading">Loading comments...</div></div>
          ${renderTopLevelForm(r.id, isMine)}
        </div>
      </article>`;
  }).join("");
}

// The review author may not post a top-level comment on their own review (create_comment()
// rejects it), so a note is shown instead of the form. They can still reply below.
function renderTopLevelForm(reviewId, isMine) {
  if (isMine) {
    return `<div class="comment-note">This is your review. You can't post a top-level comment on it,
            but you can reply to comments from other members.</div>`;
  }
  return `
    <form class="comment-form" data-review-id="${reviewId}" data-parent-id="" novalidate>
      <textarea class="form-control comment-input" name="commentText" rows="2"
                placeholder="Write a comment on this review..."></textarea>
      <div class="comment-form-actions">
        <button type="submit" class="btn btn-primary btn-sm">Post Comment</button>
      </div>
    </form>`;
}

// ---------------------------------------------------------------------
// Comment threads
// ---------------------------------------------------------------------
async function loadThread(reviewId) {
  const threadEl = document.getElementById(`thread-${reviewId}`);
  try {
    const data = await apiRequest("GET", `/api/comment/retrieve?reviewId=${encodeURIComponent(reviewId)}`);
    if (!data.success) {
      threadEl.innerHTML = "";
      showThreadMessage(reviewId, data.message || "Failed to load comments.", "error");
      return;
    }
    threads[reviewId] = data.comments;
    renderThread(reviewId, data.comments);
  } catch (err) {
    if (err.message !== "Session expired") {
      threadEl.innerHTML = "";
      showThreadMessage(reviewId, "Failed to load comments. Please try again.", "error");
    }
  }
}

// get_comments() already returns rows in thread order (each comment followed by its
// replies, oldest first) with a depth value, so the rows are rendered in that order
// and indented by depth.
function renderThread(reviewId, comments) {
  const threadEl = document.getElementById(`thread-${reviewId}`);
  const reviewAuthor = document.getElementById(`review-${reviewId}`).dataset.reviewAuthor;
  const iAmReviewAuthor = reviewAuthor === currentUser.username;

  document.getElementById(`count-${reviewId}`).textContent = `(${comments.length})`;

  if (comments.length === 0) {
    threadEl.innerHTML = `<div class="comment-empty">No comments yet.</div>`;
    return;
  }

  const byId = Object.fromEntries(comments.map((c) => [c.commentId, c]));

  threadEl.innerHTML = comments.map((c) => {
    const isMine = String(c.memberId) === String(currentUser.id);
    const parent = c.parentCommentId ? byId[c.parentCommentId] : null;
    // The review author may only reply to OTHER members' comments (create_comment() rule)
    const canReply = !(iAmReviewAuthor && isMine);
    const indent = Math.min(c.depth, 6); // deeper levels stop indenting so text stays readable

    return `
      <div class="comment ${c.depth > 0 ? "comment-reply" : ""}" id="comment-${c.commentId}"
           style="--indent: ${indent}" data-comment-id="${c.commentId}">
        <div class="comment-header">
          <span class="comment-author">${escapeHtml(c.memberUsername)}</span>
          ${c.memberUsername === reviewAuthor ? '<span class="badge badge-author">Review author</span>' : ""}
          ${isMine ? '<span class="badge badge-you">You</span>' : ""}
          <span class="comment-date">${formatDate(c.createdAt)}</span>
        </div>
        ${parent ? `<div class="comment-replying">↳ replying to ${escapeHtml(parent.memberUsername)}</div>` : ""}
        <div class="comment-text">${escapeHtml(c.commentText)}</div>
        <div class="comment-actions">
          ${canReply ? `<button type="button" class="link-btn" data-action="reply"
                          data-review-id="${reviewId}" data-comment-id="${c.commentId}">Reply</button>` : ""}
          ${isMine ? `<button type="button" class="link-btn link-danger" data-action="delete"
                         data-review-id="${reviewId}" data-comment-id="${c.commentId}">Delete</button>` : ""}
        </div>
        <div class="reply-slot" id="reply-slot-${c.commentId}"></div>
      </div>`;
  }).join("");
}

// Click handling for every thread on the page (event delegation)
function handleThreadClick(e) {
  const btn = e.target.closest("button[data-action]");
  if (!btn) return;
  const reviewId = btn.dataset.reviewId;
  const commentId = btn.dataset.commentId;

  if (btn.dataset.action === "reply") openReplyForm(reviewId, commentId);
  if (btn.dataset.action === "cancel-reply") document.getElementById(`reply-slot-${commentId}`).innerHTML = "";
  if (btn.dataset.action === "delete") deleteComment(reviewId, commentId);
}

function openReplyForm(reviewId, commentId) {
  // Only one reply form open per thread
  document.querySelectorAll(`#thread-${reviewId} .reply-slot`).forEach((s) => { s.innerHTML = ""; });
  const slot = document.getElementById(`reply-slot-${commentId}`);
  const author = threads[reviewId]?.find((c) => String(c.commentId) === String(commentId))?.memberUsername || "";
  slot.innerHTML = `
    <form class="comment-form reply-form" data-review-id="${reviewId}" data-parent-id="${commentId}" novalidate>
      <textarea class="form-control comment-input" name="commentText" rows="2"
                placeholder="Reply to ${escapeHtml(author)}..."></textarea>
      <div class="comment-form-actions">
        <button type="submit" class="btn btn-primary btn-sm">Post Reply</button>
        <button type="button" class="btn btn-secondary btn-sm" data-action="cancel-reply"
                data-comment-id="${commentId}">Cancel</button>
      </div>
    </form>`;
  slot.querySelector("textarea").focus();
}

function handleCommentSubmit(e) {
  const form = e.target.closest("form.comment-form");
  if (!form) return;
  e.preventDefault();
  createComment(form);
}

// ---------------------------------------------------------------------
// Create / delete (the database decides whether each action is allowed)
// ---------------------------------------------------------------------

// POST /api/comment/create -> create_comment(member from token, reviewId, text, parentCommentId)
async function createComment(form) {
  const reviewId = form.dataset.reviewId;
  const parentCommentId = form.dataset.parentId || null; // empty = top-level comment
  const textarea = form.querySelector("textarea");
  const submitBtn = form.querySelector("button[type='submit']");
  const originalLabel = submitBtn.textContent;

  hideThreadMessage(reviewId);
  submitBtn.disabled = true;
  submitBtn.textContent = "Posting...";

  try {
    const data = await apiRequest("POST", "/api/comment/create", {
      reviewId: Number(reviewId),
      commentText: textarea.value, // blank text is rejected by create_comment()
      parentCommentId: parentCommentId ? Number(parentCommentId) : null,
    });
    if (data.success) {
      if (!parentCommentId) textarea.value = ""; // reply forms disappear when the thread re-renders
      await loadThread(reviewId);
      showThreadMessage(reviewId, data.message, "success");
      const newId = (data.message.match(/\d+/) || [])[0]; // "Comment 7 created..." / "Reply 7 to..."
      highlightComment(newId);
    } else {
      showThreadMessage(reviewId, data.message, "error"); // e.g. 403 from create_comment()
    }
  } catch (err) {
    if (err.message !== "Session expired") showThreadMessage(reviewId, "Cannot connect to server. Please try again.", "error");
  }
  submitBtn.disabled = false;
  submitBtn.textContent = originalLabel;
}

// DELETE /api/comment/delete -> delete_comment(member from token, commentId)
async function deleteComment(reviewId, commentId) {
  const replies = countReplies(reviewId, commentId);
  const confirmed = window.confirm(
    "Are you sure you want to delete this comment?" +
    (replies > 0 ? `\n\nThis will also delete ${replies} repl${replies === 1 ? "y" : "ies"} underneath it.` : "") +
    "\n\nThis cannot be undone."
  );
  if (!confirmed) return;

  hideThreadMessage(reviewId);
  try {
    const data = await apiRequest("DELETE", "/api/comment/delete", { commentId: Number(commentId) });
    if (data.success) {
      await loadThread(reviewId); // reload: the deleted comment's replies are gone too
      showThreadMessage(reviewId, data.message, "success");
    } else {
      showThreadMessage(reviewId, data.message, "error"); // e.g. 403 not your comment
    }
  } catch (err) {
    if (err.message !== "Session expired") showThreadMessage(reviewId, "Cannot connect to server. Please try again.", "error");
  }
}

// Replies under a comment = the rows after it with a greater depth (thread order from get_comments).
// Only used for the confirmation text; the database deletes them via ON DELETE CASCADE.
function countReplies(reviewId, commentId) {
  const rows = threads[reviewId] || [];
  const i = rows.findIndex((c) => String(c.commentId) === String(commentId));
  if (i < 0) return 0;
  let n = 0;
  for (let j = i + 1; j < rows.length && rows[j].depth > rows[i].depth; j++) n++;
  return n;
}

// ---------------------------------------------------------------------
// Small UI helpers (per-review message box; showMessage() in common.js uses the page box)
// ---------------------------------------------------------------------
function showThreadMessage(reviewId, msg, type) {
  const el = document.getElementById(`msg-${reviewId}`);
  el.textContent = msg;
  el.className = `message thread-message ${type}`;
}

function hideThreadMessage(reviewId) {
  document.getElementById(`msg-${reviewId}`).className = "message hidden thread-message";
}

function highlightComment(commentId) {
  const el = commentId && document.getElementById(`comment-${commentId}`);
  if (!el) return;
  el.classList.add("comment-new");
  el.scrollIntoView({ behavior: "smooth", block: "nearest" });
  setTimeout(() => el.classList.remove("comment-new"), 2500);
}
