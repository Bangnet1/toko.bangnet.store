-- Prevent future objects created in public from inheriting broad browser-role grants.
-- Existing objects and their explicit grants are not changed by this migration.
-- Future API-exposed tables/functions must receive deliberate, object-specific grants.
-- This migration does not modify payment, order-creation, stock-release, or Midtrans functions.

begin;

-- Tables: do not grant browser roles blanket CRUD or structural privileges by default.
alter default privileges for role postgres in schema public
  revoke all on tables from anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke all on tables from anon, authenticated;

-- Functions: avoid the PostgreSQL default PUBLIC EXECUTE grant for new functions.
alter default privileges for role postgres in schema public
  revoke execute on functions from public, anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke execute on functions from public, anon, authenticated;

commit;
