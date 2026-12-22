const express = require("express");
const router = express.Router();
const adminController = require("../controllers/adminController");
const { verifyToken, verifyAdmin } = require("../middleware/auth");

// Every route in this file is admin-only: verifyToken checks the login token (401/403),
// then verifyAdmin checks the token's role is ADMIN (403). This runs on the server,
// so hiding the page in the browser is not the only protection.
router.use(verifyToken, verifyAdmin);

router.get("/dashboard/salesOrderSummary", adminController.getSaleOrderSummary);

module.exports = router;
