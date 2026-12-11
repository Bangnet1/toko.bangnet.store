# Stage 3 — Supabase ACL / RLS audit

Status: audit complete; migration prepared on `security/critical-checkout-auth`.
Production database remains unchanged.

## Scope reviewed
- Public-schema table grants and RLS flags.
- Public-schema RLS policies and predicates.
- Public-schema function execution grants and SECURITY DEFINER declarations.
- Supabase Security Advisor findings.
- Storefront `src/App.tsx` and admin dashboard `src/App.tsx` data access.

## Findings

### 1. Critical ACL concern: TRUNCATE
The `anon` and `authenticated` roles have effective TRUNCATE privileges on public tables. RLS does not protect TRUNCATE. This includes important store tables such as `products`, `store_orders`, `store_settings`, and related tables.

### 2. Anonymous DML grants exceed current storefront needs
The current storefront reads catalog, categories, settings, and reviews publicly. Checkout and payment-proof upload are performed through Edge Functions. Admin writes are performed through an authenticated session and existing admin-only RLS policies.

The prepared migration therefore preserves public SELECT, revokes anonymous INSERT/UPDATE/DELETE on current store tables, and revokes TRUNCATE from browser-facing roles across the public schema.

### 3. RLS status and policies
All public tables returned by the audit have RLS enabled. Admin policies for products, categories, orders, and settings are scoped to the configured admin email. Customer review insertion is scoped to the signed-in user and a paid order. Public catalog/settings/review reads remain intentional.

`store_order_tracking_limits` has RLS enabled and no policies. It is accessed through a server-side SECURITY DEFINER rate-limit function; no browser table grants are present.

### 4. SECURITY DEFINER RPCs
`store_get_trending_products()` and `store_get_trending_categories()` are callable by anon and authenticated. They are used by the storefront catalog and return only aggregate trend fields. This is an intentional public surface; do not revoke EXECUTE without replacing the storefront calls.

`store_create_order()` and `store_check_tracking_rate_limit()` are not executable by anon/authenticated in the inspected ACL. They remain server-side operations.

### 5. Supabase Security Advisor
Observed findings:
- RLS enabled without policy on `store_order_tracking_limits` (expected server-only table).
- Publicly executable SECURITY DEFINER trending RPCs (intentional aggregate endpoints; review their output contract).
- Leaked-password protection disabled (Auth dashboard setting; not changed).

## Prepared migration
`supabase/migrations/202612110006_stage3_harden_storefront_grants.sql`

The migration:
- Revokes TRUNCATE from PUBLIC, anon, and authenticated on all public tables.
- Revokes anonymous INSERT/UPDATE/DELETE on products, product_categories, store_orders, store_settings, store_product_reviews, and store_fulfillments.
- Preserves public SELECT and authenticated admin operations governed by RLS.
- Does not modify policies, functions, data, storage, or service_role grants.
- Intentionally leaves legacy `sales_orders` anonymous INSERT untouched pending separate dependency review.

## Not performed
No production DDL/ACL change, migration application, deployment, PR merge, customer/order/stock mutation, or Supabase Auth setting change.

## Required before production application
1. Review this migration and confirm no external client relies on anonymous writes to the listed tables.
2. Run a staging/isolated test for public catalog, sign-in, admin product/category edits, settings toggle, order review, checkout, payment proof, and order processing.
3. Explicitly authorize applying the migration to production.
4. Re-run ACL checks and Security Advisor after application.
