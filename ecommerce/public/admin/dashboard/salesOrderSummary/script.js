// Admin Dashboard – Sales Order Summary: /admin/dashboard/salesOrderSummary/
//   GET /api/admin/dashboard/salesOrderSummary?groupBy=...&sortBy=...   (admin only)
//     -> adminController.getSaleOrderSummary -> adminModel -> get_sale_order_summary()
//
// All joining, filtering, grouping, aggregation and sorting is done by the database
// function get_sale_order_summary() (AdminDashboard.sql). This page only sends the
// selected options, then formats and displays the rows that come back. The stat cards
// use the same function with groupBy=OVERALL, so their totals also come from the database.
// Shared helpers (apiRequest, escapeHtml, getTokenPayload, isTokenExpired, logout)
// come from /review/common.js.

const API_URL = "/api/admin/dashboard/salesOrderSummary";

// The rows and columns currently in the table (used by Export CSV)
let currentResult = { groupBy: "NONE", columns: [], rows: [] };
let latestRequest = 0; // ignores slower, older responses if the filters change quickly

document.addEventListener("DOMContentLoaded", () => {
  // Hide the page from non-admins. This is only for convenience: the API itself is
  // protected by verifyToken + verifyAdmin (routes/admin.js), so it cannot be bypassed here.
  const token = localStorage.getItem("token");
  const payload = token && !isTokenExpired(token) ? getTokenPayload(token) : null;
  if (!payload || payload.role !== 1) {
    window.location.href = "/auth/login";
    return;
  }
  document.getElementById("navUsername").textContent = payload.username || "Admin";

  // Every filter, sort and grouping control refreshes the dashboard when it changes
  document.querySelectorAll(".filter-panel .filter-input").forEach((el) => {
    el.addEventListener("change", loadSummary);
  });

  loadSummary();
});

// ---------------------------------------------------------------------
// Filters -> query string
// ---------------------------------------------------------------------

// Reads the form. Values are passed to the database exactly as selected;
// an empty value means "no filter" (the function then uses its default).
function getFilters() {
  const value = (id) => document.getElementById(id).value;
  return {
    groupBy: value("groupBy"),
    sortBy: value("sortBy"),
    sortDir: value("sortDir"),
    gender: value("genderFilter"),
    productType: value("productCategory"),
    ageGroup: value("ageGroup"),
    startDate: value("startDate"),
    endDate: value("endDate"),
    status: value("statusFilter"),
    limit: value("limit"),
  };
}

function buildQuery(filters) {
  const params = new URLSearchParams();
  Object.entries(filters).forEach(([key, val]) => {
    if (val !== "" && val !== null && val !== undefined) params.append(key, val);
  });
  return params.toString();
}

// ---------------------------------------------------------------------
// Load table + stat cards
// ---------------------------------------------------------------------
async function loadSummary() {
  const filters = getFilters();
  const requestId = ++latestRequest;
  const columns = getColumns(filters.groupBy);

  hideDashboardMessage();
  showLoadingRows(columns);

  // Stat cards: same filters, summarised into one row by the database (groupBy=OVERALL).
  // Sorting and the row limit only affect the table, not the overall totals.
  const statFilters = { ...filters, groupBy: "OVERALL", sortBy: "", sortDir: "", limit: "" };

  try {
    const [tableData, statData] = await Promise.all([
      apiRequest("GET", `${API_URL}?${buildQuery(filters)}`),
      apiRequest("GET", `${API_URL}?${buildQuery(statFilters)}`),
    ]);
    if (requestId !== latestRequest) return; // a newer request has started

    if (!tableData.success || !statData.success) {
      // e.g. 400 "Start date (...) cannot be after end date (...)." from the database,
      // or 403 "Access denied. Admins only." from the middleware
      showDashboardMessage((tableData.success ? statData : tableData).message || "Failed to load data.", "error");
      clearTable();
      return;
    }

    currentResult = { groupBy: filters.groupBy, columns, rows: tableData.summary };
    renderTable(tableData.summary);
    updateStatCards(statData.summary);
  } catch (err) {
    if (requestId !== latestRequest || err.message === "Session expired") return;
    showDashboardMessage("Cannot connect to server. Please try again.", "error");
    clearTable();
  }
}

// ---------------------------------------------------------------------
// Stat cards (values from the OVERALL row of get_sale_order_summary)
// ---------------------------------------------------------------------
function updateStatCards(rows) {
  // OVERALL returns one row, or no rows when nothing matches the filters
  const overall = rows[0] || { orderCount: 0, totalSpending: 0, memberCount: 0, avgOrderValue: null };

  document.getElementById("statTotalOrders").textContent = overall.orderCount;
  document.getElementById("statTotalRevenue").textContent = formatMoney(overall.totalSpending);
  document.getElementById("statTotalCustomers").textContent = overall.memberCount;
  document.getElementById("statAvgOrder").textContent = formatMoney(overall.avgOrderValue ?? 0);
}

// ---------------------------------------------------------------------
// Table columns for each Group By mode
//   text(row)  -> plain value, used in the table and in the CSV
//   html(row)  -> optional richer cell (badges); falls back to the escaped text
// Field names are the camelCase columns returned by get_sale_order_summary().
// ---------------------------------------------------------------------
function getColumns(groupBy) {
  const col = {
    orders:    { header: "Orders", num: true, text: (r) => r.orderCount },
    customers: { header: "Customers", num: true, text: (r) => r.memberCount },
    quantity:  { header: "Qty Sold", num: true, text: (r) => formatNumber(r.totalQuantity) },
    spending:  { header: "Total Spending", num: true, strong: true, text: (r) => formatMoney(r.totalSpending) },
    avgOrder:  { header: "Avg Order Value", num: true, text: (r) => formatMoney(r.avgOrderValue) },
    latest:    { header: "Latest Order", text: (r) => formatDay(r.latestOrderDate) },
    gender:    { header: "Gender", text: (r) => formatGender(r.gender) },
    category:  { header: "Category", text: (r) => r.productType || "–", html: (r) => categoryBadge(r.productType) },
    unitPrice: { header: "Unit Price", num: true, text: (r) => formatMoney(r.unitPrice) },
    group:     (header) => ({ header, strong: true, text: (r) => r.groupLabel }),
  };

  switch (groupBy) {
    case "MEMBER":
      return [col.group("Member"), col.gender, col.orders,
              { ...col.quantity, header: "Qty Bought" }, col.spending, col.avgOrder, col.latest];
    case "PRODUCT":
      return [col.group("Product"), col.category, col.unitPrice, col.orders, col.customers,
              col.quantity, { ...col.spending, header: "Total Sales" }, col.latest];
    case "PRODUCT_TYPE":
      return [col.group("Product Category"), col.orders, col.customers, col.quantity,
              { ...col.spending, header: "Total Sales" }, col.avgOrder, col.latest];
    case "AGE_GROUP":
      return [col.group("Age Group"), col.orders, col.customers, col.quantity, col.spending, col.avgOrder, col.latest];
    case "GENDER":
      return [col.group("Gender"), col.orders, col.customers, col.quantity, col.spending, col.avgOrder, col.latest];
    case "OVERALL":
      return [col.group("Summary"), col.orders, col.customers, col.quantity, col.spending, col.avgOrder, col.latest];
    default: // NONE: one row per order line, as in the CA1 brief (p.11)
      return [
        { header: "Order ID", strong: true, text: (r) => `#${r.orderId}` },
        { header: "Order Date", text: (r) => formatDay(r.orderDatetime) },
        { header: "Customer Name", text: (r) => r.username },
        col.gender,
        { header: "Product Name", text: (r) => r.productName || "(no items)" },
        col.category,
        { header: "Qty", num: true, text: (r) => formatNumber(r.totalQuantity) },
        col.unitPrice,
        { header: "Total Amount", num: true, strong: true, text: (r) => formatMoney(r.totalSpending) },
        { header: "Status", text: (r) => r.orderStatus || "–", html: (r) => statusBadge(r.orderStatus) },
      ];
  }
}

// ---------------------------------------------------------------------
// Table rendering
// ---------------------------------------------------------------------
function renderTableHead(columns) {
  document.getElementById("summaryTableHead").innerHTML =
    `<tr>${columns.map((c) => `<th class="${c.num ? "num" : ""}">${c.header}</th>`).join("")}</tr>`;
}

function renderTable(rows) {
  const { columns, groupBy } = currentResult;
  const tbody = document.getElementById("summaryTableBody");
  const noun = groupBy === "NONE" ? "record" : "group";
  document.getElementById("resultCount").textContent =
    `${rows.length} ${noun}${rows.length !== 1 ? "s" : ""} found`;

  renderTableHead(columns);

  if (rows.length === 0) {
    tbody.innerHTML = placeholderRow(columns.length, "🔍", "No records match your filter criteria.");
    return;
  }

  tbody.innerHTML = rows.map((row) => `
    <tr>${columns.map((c) => {
      const content = c.html ? c.html(row) : escapeHtml(c.text(row));
      const classes = [c.num ? "num" : "", c.strong ? "strong" : ""].join(" ").trim();
      return `<td class="${classes}">${content}</td>`;
    }).join("")}</tr>`).join("");
}

function showLoadingRows(columns) {
  renderTableHead(columns);
  document.getElementById("resultCount").textContent = "Loading...";
  document.getElementById("summaryTableBody").innerHTML = Array(5).fill(0).map(() => `
    <tr class="loading-row">${columns.map(() => `<td><div class="loading-cell"></div></td>`).join("")}</tr>`).join("");
}

function placeholderRow(colspan, icon, text) {
  return `
    <tr>
      <td colspan="${colspan}" class="table-placeholder">
        <div class="placeholder-content">
          <div class="placeholder-icon">${icon}</div>
          <p>${text}</p>
        </div>
      </td>
    </tr>`;
}

function clearTable() {
  currentResult = { groupBy: currentResult.groupBy, columns: currentResult.columns, rows: [] };
  const columns = getColumns(document.getElementById("groupBy").value);
  renderTableHead(columns);
  document.getElementById("resultCount").textContent = "No data loaded";
  document.getElementById("summaryTableBody").innerHTML =
    placeholderRow(columns.length, "📊", "No data to display. Adjust the filters and click <strong>Search</strong>.");
  ["statTotalOrders", "statTotalRevenue", "statTotalCustomers", "statAvgOrder"]
    .forEach((id) => { document.getElementById(id).textContent = "–"; });
}

// Resets every control to the function's defaults and reloads
// (all dates, all categories/genders/age groups, CANCELLED excluded, latest order first).
function resetFilters() {
  document.getElementById("groupBy").value = "NONE";
  document.getElementById("startDate").value = "";
  document.getElementById("endDate").value = "";
  document.getElementById("productCategory").value = "";
  document.getElementById("genderFilter").value = "";
  document.getElementById("ageGroup").value = "";
  document.getElementById("statusFilter").value = "";
  document.getElementById("sortBy").value = "ORDER_DATE";
  document.getElementById("sortDir").value = "DESC";
  document.getElementById("limit").value = "";
  loadSummary();
}

// ---------------------------------------------------------------------
// Export CSV: exactly the rows and columns currently shown in the table
// ---------------------------------------------------------------------
function exportCSV() {
  const { columns, rows, groupBy } = currentResult;
  if (rows.length === 0) {
    showDashboardMessage("No data to export. Please load results first.", "error");
    return;
  }

  const csvCell = (value) => {
    const text = String(value ?? "");
    return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
  };
  const lines = [
    columns.map((c) => csvCell(c.header.toUpperCase())).join(","),
    ...rows.map((row) => columns.map((c) => csvCell(c.text(row))).join(",")),
  ];

  // "\uFEFF" (byte order mark) lets Excel read the file as UTF-8
  const blob = new Blob(["\uFEFF" + lines.join("\r\n")], { type: "text/csv;charset=utf-8" });
  const link = document.createElement("a");
  link.href = URL.createObjectURL(blob);
  link.download = `sales_order_summary_${groupBy.toLowerCase()}_${new Date().toISOString().slice(0, 10)}.csv`;
  document.body.appendChild(link);
  link.click();
  link.remove();
  URL.revokeObjectURL(link.href);
}

// ---------------------------------------------------------------------
// Formatting helpers (display only; no calculations)
// ---------------------------------------------------------------------
function formatMoney(value) {
  return value === null || value === undefined ? "–" : `S$${Number(value).toFixed(2)}`;
}

function formatNumber(value) {
  return value === null || value === undefined ? "–" : String(Number(value));
}

// Timestamps arrive as UTC ISO strings; shown as a date in the browser's time zone, e.g. "08 Jan 2025"
function formatDay(value) {
  if (!value) return "–";
  return new Date(value).toLocaleDateString("en-SG", { day: "2-digit", month: "short", year: "numeric" });
}

function formatGender(value) {
  return { M: "Male", F: "Female" }[value] || value || "–";
}

function categoryBadge(type) {
  return type ? `<span class="status-badge category-badge">${escapeHtml(type)}</span>` : "–";
}

function statusBadge(status) {
  const cls = { COMPLETED: "status-completed", PACKING: "status-packing", CANCELLED: "status-cancelled" }[status] || "";
  return status ? `<span class="status-badge ${cls}">${escapeHtml(status)}</span>` : "–";
}

function showDashboardMessage(msg, type) {
  const el = document.getElementById("message");
  el.textContent = msg;
  el.className = `message ${type}`;
}

function hideDashboardMessage() {
  document.getElementById("message").className = "message hidden";
}
