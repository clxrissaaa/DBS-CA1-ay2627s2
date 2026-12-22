const adminModel = require("../models/adminModel"); // model functions that call the DB functions

// Turns a database error into an HTTP response (same pattern as reviewController.js,
// plus the two PostgreSQL date errors that the dashboard's date filters can cause).
// The database decides WHAT is wrong (via the error code); this only picks the HTTP status
// and passes the database's message on to the page.
const handleDbError = (err, res) => {
  switch (err.code) {
    case "22023": // invalid_parameter_value (raised by get_sale_order_summary)
      return res.status(400).json({ success: false, message: err.message }); // 400 = bad input
    case "22007": // invalid_datetime_format, e.g. "01/02/2025" or "abc" sent as a date
    case "22008": // datetime_field_overflow, e.g. "2025-13-45" (no 13th month)
      return res.status(400).json({ success: false, message: "Invalid date. Please use a valid date in the format YYYY-MM-DD." });
    case "22P02": // invalid_text_representation, e.g. "abc" sent as the limit
    case "22003": // numeric_value_out_of_range, e.g. a limit too large for INTEGER
      return res.status(400).json({ success: false, message: "Invalid input. Please check the values entered." });
    default:
      console.error(err); // unexpected error: log details for the developer only
      return res.status(500).json({ success: false, message: "Server error." }); // hide details from the user
  }
};

// Query-string values are text. A missing or empty value ("" from an "All" dropdown option)
// is sent to the database as null, meaning "no filter / use the default".
const optional = (value) => (value === undefined || value === "" ? null : value);

// GET /api/admin/dashboard/salesOrderSummary?groupBy=PRODUCT&sortBy=TOTAL_QUANTITY&limit=5
// Only reachable by admins (verifyToken + verifyAdmin in routes/admin.js).
const getSaleOrderSummary = async (req, res) => {
  const filters = {
    groupBy: optional(req.query.groupBy),
    sortBy: optional(req.query.sortBy),
    sortDir: optional(req.query.sortDir),
    gender: optional(req.query.gender),
    productType: optional(req.query.productType),
    ageGroup: optional(req.query.ageGroup),
    startDate: optional(req.query.startDate),
    endDate: optional(req.query.endDate),
    status: optional(req.query.status),
    limit: optional(req.query.limit),
  };
  try {
    const summary = await adminModel.getSaleOrderSummary(filters); // all logic runs in the DB function
    res.json({ success: true, count: summary.length, summary });
  } catch (err) {
    handleDbError(err, res); // e.g. 400 "Invalid gender "X". Use M or F."
  }
};

// Export the functions so routes/admin.js can use them
module.exports = { getSaleOrderSummary };
