# HydroMax Shop: ST0525 Database Systems CA1

An online shop for stainless steel bottles, built with **Node.js (Express)** and **PostgreSQL**.
Starting from the provided code base, this project adds three features:

1. **Review management**: members review products they bought in a COMPLETED order, and can update or delete their own reviews.
2. **Comment management**: members comment on reviews and reply to comments at any depth. Comments are shown as nested threads on the single product page.
3. **Admin dashboard**: a Sales Order Summary that filters, sorts, groups and summarises sales data, with CSV export.

All business rules, validation and summarising are done in **PostgreSQL user-defined functions**. The Express
backend only passes values to those functions and turns their errors into HTTP responses.

---

## 1. Prerequisites


npm dependencies (from `ecommerce/package.json`): `express`, `pg`, `bcrypt`, `jsonwebtoken`, `dotenv`;
dev dependency `nodemon`.

## 2. Installation

```bash
git clone https://github.com/clxrissaaa/DBS-CA1-ay2627s2.git
cd DBS-CA1-ay2627s2/ecommerce
npm install
```

All commands below are run inside the `ecommerce/` folder.

## 3. Environment variables

The app reads its settings from a file named `.env` in the `ecommerce/` folder. This file is **not stored in Git**
(it holds a database password), so create it yourself with these keys:

```env
PORT=3000
DB_HOST=localhost
DB_PORT=5432
DB_USER=postgres
DB_PASSWORD=<your PostgreSQL password>
DB_NAME=ecommerce
JWT_SECRET=<any long random string>
JWT_EXPIRES_IN=1h
```

| Key | Used by | Meaning |
|---|---|---|
| `PORT` | `app.js` | Port the web server listens on (defaults to 3000 if not set) |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` | `config/database.js` | PostgreSQL connection |
| `JWT_SECRET` | `controllers/authController.js`, `middleware/auth.js` | Secret used to sign and verify login tokens |
| `JWT_EXPIRES_IN` | `controllers/authController.js` | How long a login lasts, e.g. `1h` or `1d` |

## 4. Database setup

Create a database called `ecommerce` (the name must match `DB_NAME`), then run the SQL files in pgAdmin's Query
Tool **in this order**:

| # | File | What it does |
|---|---|---|
| 1 | `CreateDbTable.sql` | Creates the 5 original tables: `member_role`, `member`, `product`, `sale_order`, `sale_order_item`. **Warning:** it first drops them, deleting their data |
| 2 | `SeedData.sql` | Inserts the original sample data (members, products, orders) |
| 3 | `ReviewFeature.sql` | Creates the `review` and `comment` tables, their constraints and indexes, and the review functions |
| 4 | `ReviewSeedData.sql` | *(Optional)* Sample reviews and comments. Safe to run again: rows that already exist are skipped |
| 5 | `CommentFeature.sql` | Comment functions |
| 6 | `AdminDashboard.sql` | Dashboard function `get_sale_order_summary` |

Files 3, 5 and 6 use `CREATE TABLE IF NOT EXISTS` / `CREATE OR REPLACE FUNCTION`, so they can be re-run without losing data.

`functions_&_stored_procedures.sql` is a plain-text **schema-only export** of the deployed database (all tables and
functions, no data), exported as required by the CA1 brief. It is for reference; use the files above for setup.

### Database functions

| Function | Purpose |
|---|---|
| `create_review(member_id, product_id, rating, review_text)` | Create a review; the product must be in one of the member's COMPLETED orders |
| `update_review(member_id, review_id, rating, review_text)` | Update the member's own review (refreshes "Last Updated") |
| `delete_review(member_id, review_id)` | Delete the member's own review; its comments are deleted by `ON DELETE CASCADE` |
| `get_reviews(member_id)` | All reviews written by the member |
| `get_reviewable_products(member_id)` | Helper: products the member may review (fills the create-review dropdown) |
| `create_comment(member_id, review_id, comment_text, parent_comment_id)` | Top-level comment (`parent_comment_id` NULL) or a reply |
| `get_comments(review_id)` | All comments on a review in thread order, with a `depth` for nesting (recursive CTE) |
| `delete_comment(member_id, comment_id)` | Delete the member's own comment; its replies cascade |
| `get_sale_order_summary(...)` | Dashboard data: joins member, sale_order, sale_order_item and product; filters, groups, aggregates and sorts |

Errors are raised with SQLSTATE codes that the controllers map to HTTP statuses:
`22023` invalid input → 400, `P0002` not found → 404, `42501` not allowed → 403.

## 5. Running the application

```bash
npm start        # node app.js
# or, restarting automatically on file changes:
npm run dev      # nodemon app.js
```

Then open **http://localhost:3000** (or the `PORT` you set). Each SQL query is logged in the terminal.

## 6. Logging in

Accounts come from `SeedData.sql`:

- **Admin:** the member with role `ADMIN` (`member_role` id 1). Logging in as admin opens the Admin Dashboard.
- **Members:** any member with role `USER`. Logging in as a member opens the product list.

The login page shows a **Demo Credentials** panel with a ready-to-use admin account and member account.
New accounts created on the Register page are always members (`USER`).

## 7. Pages

| URL | Who | Page |
|---|---|---|
| `/auth/login` | Everyone | Login |
| `/auth/register` | Everyone | Register a member account |
| `/product/retrieve` | Member | All products |
| `/product/retrieve/single/?productId=2` | Member | **Single product**: details, its reviews, and nested comments under each review |
| `/review/create` | Member | Write a review (only products from COMPLETED orders are offered) |
| `/review/retrieve/all` | Member | My reviews, with Update and Delete buttons |
| `/review/update?reviewId=N` | Member | Update one of my reviews |
| `/review/delete?reviewId=N` | Member | Delete one of my reviews (also deletes its comments) |
| `/admin/dashboard/salesOrderSummary` | Admin only | Sales Order Summary dashboard |

## 8. API endpoints

Every endpoint except login and register needs the header `Authorization: Bearer <token>`.
The member ID is always taken from the verified token, never from the request body.

| Method | Endpoint | Database function |
|---|---|---|
| POST | `/api/auth/login`, `/api/auth/register` | (template code) |
| GET | `/api/product/retrieve/all` | (template code) |
| GET | `/api/product/retrieve/:id` | Product details + its reviews |
| POST | `/api/review/create` | `create_review` |
| GET | `/api/review/retrieve/all` | `get_reviews` |
| PUT | `/api/review/update` | `update_review` |
| DELETE | `/api/review/delete` | `delete_review` |
| GET | `/api/review/reviewable-products` | `get_reviewable_products` |
| POST | `/api/comment/create` | `create_comment` |
| GET | `/api/comment/retrieve?reviewId=N` | `get_comments` |
| DELETE | `/api/comment/delete` | `delete_comment` |
| GET | `/api/admin/dashboard/salesOrderSummary?...` | `get_sale_order_summary` (admin only) |

Dashboard query parameters (all optional): `groupBy`, `sortBy`, `sortDir`, `gender`, `productType`, `ageGroup`,
`startDate`, `endDate`, `status`, `limit`.

## 9. Features and business rules

**Reviews**
- A member can review a product only if it appears in one of their orders with status `COMPLETED`.
- Rating must be a whole number from 1 to 5; review text cannot be blank.
- Members can update or delete only their own reviews. Deleting a review deletes all its comments and replies.

**Comments**
- Any member except the review's author can post a top-level comment on a review.
- The review author cannot post a top-level comment on their own review, but can reply to other members' comments.
- Replies can be nested to any depth; each reply must belong to the same review as its parent.
- Members can delete only their own comments; deleting a comment deletes every reply under it.
- Updating comments is not required by the brief and is not implemented.

**Admin dashboard** (`get_sale_order_summary`)
- **Group by:** order lines (no grouping), member, product, product category, age group, gender, or overall total.
- **Filters:** start/end date, product category, gender, age group, order status. All can be combined.
- **Sort by:** latest order date, number of orders, total spending, quantity sold, average order value or name,
  ascending or descending, with an optional top-N limit.
- Stat cards (total orders, revenue, customers, average order value) come from the same function.
- **Export CSV** downloads exactly the rows shown in the table.
- Only admins can open the page or call its API (`verifyToken` + `verifyAdmin` middleware).

**Design assumptions** (also stated in the SQL file headers)
- A member may write more than one review of the same product, since the same product can be bought in several orders.
- Spending = quantity × the product's current `unit_price` (the price paid at the time is not stored).
- Age groups use the member's age on the order date.
- The dashboard leaves out CANCELLED orders unless a status filter asks for them.
- `comment.review_id` is stored on replies as well as top-level comments, so a review's whole thread can be fetched
  and deleted by `review_id`.

## 10. Project structure

```
ecommerce/
├── app.js                     Express app: API routes + page routes
├── config/database.js         PostgreSQL pool; converts column names to camelCase
├── middleware/auth.js         verifyToken (JWT) and verifyAdmin
├── routes/                    auth, products, reviews, comments, admin
├── controllers/               Read requests, call models, map SQLSTATE codes to HTTP statuses
├── models/                    Call the database functions with parameterised queries
├── public/                    HTML / CSS / JS pages (see section 7)
│   └── review/common.js       Shared page helpers (login check, API calls, HTML escaping)
├── CreateDbTable.sql, SeedData.sql                   Original schema and data (provided)
├── ReviewFeature.sql, ReviewSeedData.sql             Review/comment tables, review functions, sample data
├── CommentFeature.sql, AdminDashboard.sql            Comment functions, dashboard function
└── functions_&_stored_procedures.sql                 Schema-only export of the deployed database
```
