const { query } = require("../config/database"); // query() sends SQL to PostgreSQL

// get_sale_order_summary() returns a table, so we SELECT * FROM it.
// All joining, filtering, grouping, aggregation and sorting happens inside the
// database function; this only passes the values through.
// Named notation (p_x => $n) matches each value to its parameter by name,
// so the order of the parameters in the SQL function does not matter here.
// A null value means "not set": the function then uses its default
// (e.g. group by NONE, sort by ORDER_DATE DESC, CANCELLED orders excluded).
const getSaleOrderSummary = async (filters) => {
  const result = await query(
    `SELECT * FROM public.get_sale_order_summary(
       p_group_by     => $1,
       p_sort_by      => $2,
       p_sort_dir     => $3,
       p_gender       => $4,
       p_product_type => $5,
       p_age_group    => $6,
       p_start_date   => $7,
       p_end_date     => $8,
       p_status       => $9,
       p_limit        => $10
     )`,
    [
      filters.groupBy,     // $1  NONE / MEMBER / PRODUCT / PRODUCT_TYPE / AGE_GROUP / GENDER / OVERALL
      filters.sortBy,      // $2  ORDER_DATE / ORDER_COUNT / TOTAL_SPENDING / TOTAL_QUANTITY / AVG_ORDER_VALUE / NAME
      filters.sortDir,     // $3  ASC / DESC
      filters.gender,      // $4  M / F
      filters.productType, // $5  e.g. "Insulated Bottle"
      filters.ageGroup,    // $6  Under 18 / 18-24 / 25-34 / 35-44 / 45-54 / 55+
      filters.startDate,   // $7  YYYY-MM-DD
      filters.endDate,     // $8  YYYY-MM-DD (whole day included)
      filters.status,      // $9  COMPLETED / PACKING / CANCELLED / ALL
      filters.limit,       // $10 e.g. 5 for "top 5"
    ]
  );
  return result.rows; // array of summary rows (keys turned to camelCase by database.js)
};

// Export the functions so the controller can use them
module.exports = { getSaleOrderSummary };
