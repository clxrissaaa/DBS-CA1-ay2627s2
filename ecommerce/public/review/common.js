// Shared helpers for the member pages: the four review pages (create, retrieve/all,
// update, delete) and the single product page (/product/retrieve/single/).
// No business rules live here; all review and comment validation is done by the
// database functions and the backend's messages are displayed as-is.

// Redirects to login if there is no token or the token has expired.
// Returns the token, or null if a redirect happened.
function requireLogin() {
  const token = localStorage.getItem("token");
  if (!token || isTokenExpired(token)) {
    redirectToLogin();
    return null;
  }
  document.getElementById("navUsername").textContent = localStorage.getItem("username") || "User";
  return token;
}

// Decodes the JWT payload ({ id, username, role, exp }). No secret is needed to read it,
// only to verify it, so the server still checks every token. Returns null if malformed.
function getTokenPayload(token) {
  try {
    return JSON.parse(atob(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")));
  } catch (err) {
    return null;
  }
}

// Reads the "exp" claim of the JWT.
function isTokenExpired(token) {
  const payload = getTokenPayload(token);
  if (!payload) return true; // malformed token
  return payload.exp !== undefined && payload.exp * 1000 <= Date.now();
}

function redirectToLogin() {
  localStorage.removeItem("token");
  window.location.href = "/auth/login";
}

// fetch() wrapper: adds the Bearer token and JSON headers, parses the response,
// and sends the user to the login page if the token is missing/invalid/expired.
async function apiRequest(method, url, body) {
  const options = {
    method,
    headers: { Authorization: `Bearer ${localStorage.getItem("token")}` },
  };
  if (body !== undefined) {
    options.headers["Content-Type"] = "application/json";
    options.body = JSON.stringify(body);
  }
  const res = await fetch(url, options);
  const data = await res.json();

  // 401 = no token; 403 with this message = token rejected by verifyToken middleware.
  // (Other 403s are database authorisation errors and are shown to the user instead.)
  if (res.status === 401 || (res.status === 403 && data.message === "Invalid or expired token.")) {
    redirectToLogin();
    throw new Error("Session expired");
  }
  return data;
}

function showMessage(msg, type) {
  const el = document.getElementById("message");
  el.textContent = msg;
  el.className = `message ${type}`;
}

function hideMessage() {
  document.getElementById("message").className = "message hidden";
}

// Messages passed between pages (e.g. "Review 3 deleted..." shown on the list page).
function setFlashMessage(msg) {
  try { sessionStorage.setItem("reviewFlash", msg); } catch (err) { /* ignore */ }
}

function showFlashMessage() {
  try {
    const msg = sessionStorage.getItem("reviewFlash");
    if (msg) {
      sessionStorage.removeItem("reviewFlash");
      showMessage(msg, "success");
    }
  } catch (err) { /* ignore */ }
}

// Timestamps arrive as UTC ISO strings; toLocaleString shows them in the
// browser's time zone (Singapore users see SGT).
function formatDate(value) {
  if (!value) return "-";
  return new Date(value).toLocaleString("en-SG", { dateStyle: "medium", timeStyle: "short" });
}

function renderStars(rating) {
  const n = Number(rating) || 0;
  return "★".repeat(n) + "☆".repeat(Math.max(0, 5 - n));
}

// Escape user-written text before inserting it with innerHTML (prevents XSS).
function escapeHtml(value) {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

// Reads ?reviewId=... from the URL (used by the update and delete pages).
function getReviewIdFromUrl() {
  return new URLSearchParams(window.location.search).get("reviewId");
}

// Finds one of the logged-in member's own reviews via GET /api/review/retrieve/all.
async function loadOwnReview(reviewId) {
  const data = await apiRequest("GET", "/api/review/retrieve/all");
  if (!data.success) throw new Error(data.message);
  return data.reviews.find((r) => String(r.reviewId) === String(reviewId)) || null;
}

function logout() {
  localStorage.clear();
  window.location.href = "/auth/login";
}
