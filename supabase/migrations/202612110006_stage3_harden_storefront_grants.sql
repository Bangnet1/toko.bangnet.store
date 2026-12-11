-- Stage 3: tighten storefront database grants.
--
-- PREPARED ONLY. Do not apply to production until the owner explicitly
-- authorizes a database migration after reviewing this file.
--
-- RLS policies remain the row-level authorization boundary. These ACL changes
-- remove dangerous table-level operations that RLS does not protect (notably
-- TRUNCATE) and remove anonymous write grants from current storefront tables.
--
-- The storefront reads the public catalog/settings/reviews as anon. Preserve
-- SELECT grants. Admin dashboard writes continue through authenticated sessions
-- and the existing admin-only RLS policies.
--
-- Legacy public INSERT on sales_orders is intentionally not changed here:
-- it is a separate legacy checkout surface and needs an independent retirement
-- decision after confirming no external integration still depends on it.

-- TRUNCATE bypasses RLS. Remove it from browser-facing roles across public
-- tables, including unrelated public tables, without changing service_role.
REVOKE TRUNCATE ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;

-- These tables have public read use-cases but no current anonymous write path.
-- The storefront checkout and proof-upload flows use authenticated Edge
-- Functions; administrative writes use the authenticated admin dashboard.
REVOKE INSERT, UPDATE, DELETE
  ON TABLE public.products,
            public.product_categories,
            public.store_orders,
            public.store_settings,
            public.store_product_reviews,
            public.store_fulfillments
  FROM PUBLIC, anon;

-- Deliberately preserve:
--   * anon SELECT on products, product_categories, store_settings,
--     store_product_reviews (public catalog/config/reviews)
--   * authenticated CRUD as constrained by existing RLS admin policies
--   * service_role privileges for trusted Edge Functions
--   * all existing policies and data
