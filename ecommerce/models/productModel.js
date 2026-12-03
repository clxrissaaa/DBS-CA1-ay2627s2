const { query } = require("../config/database"); // query() sends SQL to PostgreSQL

// Get every product for the products page
const getAllProducts = async () => {
  const result = await query("SELECT * FROM public.product ORDER BY id"); // all products, sorted by ID
  return result.rows; // array of products
};

// Get one product by its ID
const getProductById = async (id) => {
  const result = await query("SELECT * FROM public.product WHERE id = $1", [id]); // $1 = product ID
  return result.rows[0]; // the product, or undefined if the ID does not exist
};

// Get one product plus all reviews written for it (shown on the single product page)
const getProductWithReviews = async (id) => {
  const product = await query("SELECT * FROM public.product WHERE id = $1", [id]); // the product's details
  const reviews = await query(
    `SELECT r.id, r.rating, r.review_text, r.updated_at,
            m.username AS member_username  -- reviewer's name comes from the member table
     FROM public.review r
     JOIN public.member m ON r.member_id = m.id  -- join review -> member to get the username
     WHERE r.product_id = $1                     -- only reviews for this product
     ORDER BY r.updated_at DESC`,               // newest / most recently updated first
    [id] // $1 = product ID
  );
  return { product: product.rows[0], reviews: reviews.rows }; // send both back together
};

// Export the functions so the controller can use them
module.exports = { getAllProducts, getProductById, getProductWithReviews };
