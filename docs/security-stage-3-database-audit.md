# Stage 3 — Supabase ACL / RLS hardening

Status: audit complete; least-privilege migration prepared and committed to `security/critical-checkout-auth`.
Production database remains unchanged.

## Scope reviewed
- Public-schema table grants and RLS flags.
- Public-schema RLS policies and predicates.
- Public-schema function execution grants and SECURITY DEFINER declarations.
- Supabase Security Advisor findings.
- Storefront `src/App.tsx` and admin dashboard `src/App.tsx` data access.

## Findings

### 1. Critical ACL concern: TRUNCATE
The `anon` and `authenticated` roles had effective TRUNCATE privileges on public tables. RLS does not protect TRUNCATE. This included important store tables such as `products`, `store_orders`, `store_settings`, and related tables.

### 2. Anonymous DML grants exceeded current storefront needs
The storefront reads catalog, categories, settings, and reviews publicly. Checkout and payment-proof upload are performed through Edge Functions. The admin dashboard performs authenticated writes and relies on existing admin-only RLS policies.

The prepared migration:
- Preserves anonymous SELECT on products, product_categories, store_settings, and store_product_reviews.
- Revokes anonymous INSERT/UPDATE/DELETE on products, product_categories, store_orders, store_product_reviews, and store_settings.
- Revokes anonymous UPDATE/DELETE on legacy sales_orders, while preserving anonymous INSERT because the existing RLS policy supports visitor checkout.
- Removes anonymous USAGE/SELECT/UPDATE on product and category sequences, which are no longer needed for anonymous inserts.
- Revokes TRUNCATE from PUBLIC, anon, and authenticated across all public tables.
- Preserves authenticated DML grants needed by the admin dashboard; existing RLS policies continue to decide which rows/operations are allowed.
- Does not change service_role privileges.

### 3. RLS status and policies
All public tables returned by the audit have RLS enabled. Admin policies for products, categories, orders, and settings are scoped to the configured admin email. Customer review insertion is scoped to the signed-in user and a paid order. Public catalog/settings/review reads remain intentional.

`store_order_tracking_limits` has RLS enabled and no policies. It has no browser-role table grants and is accessed through a server-side rate-limit function. Do not add a public policy.

### 4. SECURITY DEFINER RPCs
`store_get_trending_products()` and `store_get_trending_categories()` are called by the storefront catalog and return aggregate trend fields only. Their EXECUTE grants remain available to anon/authenticated so the existing storefront feature continues to work. The migration hardens both functions' search path to `pg_catalog, public, pg_temp`.

Supabase Advisor will continue to report these two functions as publicly executable SECURITY DEFINER functions. This is a documented, intentional exception because the storefront currently depends on them. Before changing this model, replace the client RPC calls with a separately reviewed safe public aggregate endpoint.

`store_create_order()` and `store_check_tracking_rate_limit()` are not executable by anon/authenticated in the inspected ACL. They remain server-side operations.

### 5. Supabase Security Advisor
Observed findings:
- RLS enabled without policy on `store_order_tracking_limits` (expected server-only table).
- Publicly executable SECURITY DEFINER trending RPCs (intentional aggregate endpoints; review their output contract).
- Leaked-password protection disabled (Auth dashboard setting; not changed).

Reference: [Supabase SECURITY DEFINER advisor guidance](https://supabase.com/docs/guides/observability/advisors?queryGroups=lint&lint=0028_anon_security_definer_function_executable).

## Prepared migration
`supabase/migrations/202612110006_harden_public_api_privileges.sql`

The migration includes post-change assertions for:
- No TRUNCATE privilege for anon/authenticated on audited public tables.
- No anonymous DML on protected storefront tables.
- Anonymous visitor INSERT on `sales_orders` remains available.
- Public storefront SELECT and authenticated admin dashboard DML grants remain present.
- Trending RPC EXECUTE grants remain present.

## Not performed
No production DDL/ACL change, migration application, deployment, PR merge, customer/order/stock mutation, or Supabase Auth setting change.

## Required before production application
1. Review the migration and confirm no external client relies on anonymous writes beyond the explicitly preserved `sales_orders` INSERT path.
2. Run an isolated/staging test for public catalog, sign-in, admin product/category edits, settings toggle, order review, checkout, payment proof, and order processing.
3. Explicitly authorize applying the migration to production.
4. Re-run ACL checks and Security Advisor after application.
