const { query } = require("../config/database"); // query() sends SQL to PostgreSQL

// Find a member by username (used when logging in)
const findByUsername = async (username) => {
  const result = await query(
    `SELECT m.id,
            m.username,
            m.email,
            m.password,            -- bcrypt hash, compared with the typed password in the controller
            m.role,
            m.gender,
            mr.name AS role_name   -- 'ADMIN' or 'USER', from the member_role table
    FROM public.member m
    JOIN public.member_role mr ON m.role = mr.id  -- join member -> member_role to get the role name
    WHERE m.username = $1`,
    [username] // $1 = username typed on the login page
  );
  return result.rows[0]; // the member, or undefined if the username does not exist
};

// Create a new member (used when registering)
const createMember = async (username, email, dob, hashedPassword, gender) => {
  const result = await query(
    // role is fixed to 2 (USER), so new sign-ups can never be admins.
    // RETURNING gives back the new row's details without a second query.
    "INSERT INTO public.member (username, email, dob, password, role, gender) VALUES ($1, $2, $3, $4, 2, $5) RETURNING id, username, email",
    [username, email, dob, hashedPassword, gender] // password is already hashed, never stored as plain text
  );
  return result.rows[0]; // the newly created member (id, username, email)
};

// Export the functions so the controller can use them
module.exports = { findByUsername, createMember };
