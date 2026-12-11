# Bangnet Store — Security Release Staging Test Plan

This plan is for an isolated staging environment only. Do not run destructive, payment, stock, or account tests against production.

## Release gates

- [ ] Frontend build passes.
- [ ] Deno unit tests and Edge Function type checks pass.
- [ ] A staging Supabase project is isolated from production data and credentials.
- [ ] Staging Edge Functions are deployed from the reviewed security branch.
- [ ] Staging migrations are applied only to the staging database after schema-drift review.
- [ ] Manual QRIS is the only payment option exposed for new storefront checkouts.
- [ ] No production migration, function deployment, settings change, or data write is part of this test.

## Checkout and authentication

1. Add an in-stock product to cart, open checkout while signed out, and confirm the login/register panel opens.
2. Refresh while the login panel is open; confirm the checkout-after-auth intent is retained.
3. Log in successfully; confirm the user returns to checkout and the cart is intact.
4. Repeat using a new staging account registration. If email confirmation is enabled, complete confirmation and verify the return flow.
5. Call the checkout Edge Function without a bearer token; expect HTTP 401 and no order creation.
6. Call it with an invalid/expired token; expect HTTP 401 and no order creation.
7. Call it with a valid staging user token; confirm the created order is linked to that authenticated user, not a caller-supplied user ID.
8. Confirm the storefront offers manual QRIS only. **Midtrans integration/callback tests are intentionally skipped for this pass at the user's request**; record as DEFERRED, not PASS. Do not initiate a real Midtrans transaction.

## Order tracking authorization

1. A signed-in owner can track their own linked order.
2. A different signed-in account cannot track that linked order, even with the correct order code and phone; expect HTTP 403.
3. An anonymous request cannot track a linked order.
4. A legacy staging order with no customer_user_id can still be tracked using its historical order-code + phone flow.
5. Every anonymous tracking request, including successful lookups, consumes the anonymous IP rate-limit budget; verify the configured threshold and expected 429 behavior in isolated staging.
6. A verified authenticated owner is not subject to the anonymous IP budget. Confirm normal 10-second authenticated tracking refreshes remain usable.

## Payment-proof upload

1. Signed-out request and invalid/expired bearer token both return HTTP 401.
2. Wrong account attempting a linked order returns HTTP 403.
3. Only pending orders with payment_provider=qris_manual accept uploads.
4. A second upload after a proof path exists returns HTTP 409.
5. Valid JPEG, PNG, WEBP, and PDF signatures are accepted when file size is 1 byte–5 MB and MIME type matches.
6. MIME spoofing, truncated files, unsupported types, empty files, and files over 5 MB are rejected.
7. If the payment-proofs bucket is missing, the endpoint fails closed; it must not create or reconfigure a bucket.
8. If the order update fails after storage upload, the just-uploaded object is removed.
9. Confirm admin verification and fulfillment continue to work for an uploaded manual QRIS proof.

## Admin and regression checks

- [ ] Admin can view the submitted proof and approve/reject it using the existing workflow.
- [ ] Stock reservation/release and fulfillment behavior remain correct.
- [ ] Product catalog, cart, variants, customer history, and existing order records render as before.
- [ ] Existing legacy orders remain accessible through their supported legacy flow.
- [ ] No customer, transaction, stock, or fulfillment data is deleted or altered during test setup.

## Evidence to record

Record staging project/environment identifier (not secrets), tested commit SHA, migration versions applied to staging, test account roles, expected/actual HTTP status codes, screenshots or sanitized logs, and any regression. Never paste access tokens, service-role keys, customer phone numbers, or payment-proof contents into the report.

## Schema drift gate — do not skip

A read-only comparison on 2026-12-11 found that the live production function `public.store_create_order` has the signature `(text, text, jsonb, uuid)` with `p_customer_user_id` defaulting to NULL. Its live body also validates and snapshots `recipient_number`. The checked-in historical migration files `202612100001_storefront_orders_midtrans.sql` and `202612100003_product_variants.sql` define only the three-argument version and do not reproduce the current live body. This indicates migration-history/schema drift (or omitted historical migrations).

### Migration ledger completeness finding

A second read-only comparison found 40 applied migration entries in the production Supabase ledger, while the security branch currently contains only 7 SQL files under `supabase/migrations`. The repository's three earlier storefront migration files do not include the production changes that add/link customer accounts, remove the legacy RPC signature, add digital fulfillment, and add the manual payment-proof path. Those applied production migration versions are absent from the branch's checked-in migration directory.

There is also a version/name mismatch for trending categories: production records version `20261211023459` (`trending_categories`), while the branch contains `202612110001_trending_categories.sql`. Do not assume these represent the same migration solely from their names.

This is a release-blocking migration-history gap. The current branch migration directory is not a complete, reproducible representation of the production database. Do not use it to provision a production-like database, and do not blindly apply its older storefront migrations to any database containing production data.

Required reconciliation before any staging migration:
1. Obtain the authoritative SQL definitions for every applied production migration missing from the repository.
2. Reconstruct and verify the exact current schema, function definitions, grants, RLS policies, triggers, and storage configuration against the live read-only snapshot.
3. Decide whether to restore missing historical migrations in their original order or create a documented baseline plus forward-only migrations. Do not rewrite already-applied migration history.
4. Test the reconstructed history on an explicitly approved isolated environment before proposing a production change.
5. Review a rollback/forward-repair plan; do not assume every DDL or data transformation can be safely rolled back.

Before staging migrations are applied, reconcile the complete migration history and current schema. Do not run the old three-argument definition over a staging schema intended to mirror production, and do not attempt to repair production from this finding. Keep production unchanged until the exact forward migration and rollback plan have been reviewed and separately approved.

## Explicit production gate

Passing this checklist does not authorize production release. Production changes require a separate explicit approval after reviewing the exact migration diff, Edge Function deployment plan, frontend deployment plan, and rollback/incident procedure.


## Read-only production schema/security inventory — 2026-12-11

The following inventory was collected from PostgreSQL catalogs and Supabase metadata only. No application/customer/order rows were selected, and no DDL, DML, settings change, or deployment was performed.

### Structural snapshot

- All 34 tables in the exposed `public` schema report RLS enabled.
- Storefront core tables include `products`, `store_orders`, `store_fulfillments`, `store_product_reviews`, `store_settings`, and `store_order_tracking_limits`. The catalog snapshot confirms primary keys, foreign keys, check constraints, and indexes exist; exact definitions must be preserved from the authoritative applied migration history rather than reconstructed from names alone.
- Store order triggers include the product-to-manager catalog synchronization trigger and the legacy `sales_orders` to manager-product creation trigger. These are important regression dependencies; stock and manager catalog tests must include trigger effects.
- Storage bucket `product-images` is public, capped at 5 MiB, and accepts JPEG/PNG/WEBP/GIF. Bucket `payment-proofs` is private, capped at 5 MiB, and currently accepts JPEG/PNG/WEBP (PDF is not enabled in production yet).
- Storage policy inventory shows an anonymous INSERT policy on `payment-proofs` scoped to the `orders` folder and image extensions, while proof SELECT/DELETE are admin-only. The security branch's authenticated, order-owner-aware upload flow is intended to replace the current public upload path; verify it in isolated testing before any production change.

### Access-control findings requiring release review

1. **Legacy sales-statistics RPC:** production `get_product_sales_stats()` is currently `SECURITY DEFINER`, uses `search_path=public`, and is executable by `anon` as well as authenticated users. Its body aggregates names and quantities from `sales_orders`. The security branch migration changes this to invoker rights and removes anonymous execution. Because production admin RLS restricts `sales_orders`, staging must prove the authenticated admin dashboard still reads the statistics correctly after the change.
2. **Legacy public order-proof upload:** production Storage currently permits anonymous uploads into the `payment-proofs/orders` path subject to extension checks. This is weaker than the branch's authenticated session + order ownership + pending manual-QRIS checks. Keep the bucket private; do not broaden its policy to make the new upload work.
3. **Public visitor counter:** `register_site_visit(text)` is `SECURITY DEFINER`, callable by anon, validates the supplied identifier length, inserts a visitor key if new, and returns the aggregate visitor count. This appears to be an intentional public counter, but its public write surface can be spammed with arbitrary identifiers. Review rate-limiting/abuse controls separately; do not silently remove it because that may break storefront analytics.
4. **Identity-bound RLS policies:** several admin policies use an email claim from the JWT, while manager tables use a fixed admin user UUID. These policy patterns are operationally brittle if the admin identity changes. Exact email/UUID values are intentionally omitted from this report. Any future conversion to a role/claims-based model needs a separately tested authorization design; do not bulk-edit these policies during this release.
5. **Broad table grants with RLS:** catalog inspection shows `anon` and `authenticated` have broad table-level privileges on some storefront tables (including products/orders/reviews/settings), while RLS policies determine effective row access. Do not interpret a missing visible row as absence of table privileges. Before production, audit effective grants at table and column level and narrow unnecessary privileges in a separately approved change.
6. **Public trend RPCs:** `store_get_trending_categories()` and `store_get_trending_products()` are `SECURITY DEFINER` and anon-executable to support public storefront rankings. Their returned aggregates should remain non-sensitive; test that future query changes never expose customer fields or order identifiers.

### Reconciliation checklist additions

- [ ] Capture complete function definitions, owners, EXECUTE ACLs, and `search_path` for all exposed-schema functions, including overloads.
- [ ] Capture exact RLS expressions and effective table/column grants, with private identity literals redacted from shared artifacts.
- [ ] Capture all non-internal triggers and their invoked function definitions; test stock and catalog synchronization regressions.
- [ ] Confirm `payment-proofs` remains private and test the authenticated upload path without opening anonymous Storage access.
- [ ] Test authenticated admin dashboard statistics after the invoker-rights RPC migration.
- [ ] Review the public visitor counter's abuse controls without changing its behavior in this release.


## Deep ACL and RPC audit — 2026-12-11

A focused read-only PostgreSQL privilege audit confirmed a high-priority production configuration issue. The audit queried catalog metadata and privilege-check functions only; it did not attempt any INSERT, UPDATE, DELETE, TRUNCATE, sequence operation, or RPC invocation.

### Critical table-privilege finding

- The `anon` role has explicit table-level privileges on 32 public tables, including SELECT, INSERT, UPDATE, DELETE, and TRUNCATE. The matching `authenticated` grants are also broad.
- All 24 tables whose names begin with `manager_` have RLS enabled, but none has FORCE ROW LEVEL SECURITY enabled.
- All 24 `manager_` tables also report `has_table_privilege('anon', table, 'TRUNCATE') = true`. Their catalog ACLs include `anon=arwdDxtm`.
- The manager tables' visible policies are scoped to `authenticated`; therefore the anon role is not admitted by those row policies for ordinary row-level operations. However, PostgreSQL TRUNCATE is not governed by RLS. The direct TRUNCATE grant is therefore a critical privilege-hardening issue even though RLS is enabled.
- The catalog also shows anonymous USAGE on five public sequences associated with product/category/sales-related tables.
- The finding establishes database-role privileges, not proof that the current storefront's public HTTP routes expose a direct TRUNCATE operation. Exploitability through the deployed API surface must be assessed separately. Do not run a destructive proof-of-concept against production.

### Anonymous RPC surface

Five public-schema functions are executable by `anon`:
- `get_product_sales_stats()` — SECURITY DEFINER; returns aggregate sales statistics and should be restricted as proposed in the security branch.
- `register_site_visit(text)` — SECURITY DEFINER; intentionally public visitor counter, but remains an abuse/rate-limit review item.
- `store_get_trending_categories()` and `store_get_trending_products()` — SECURITY DEFINER; public aggregate storefront ranking endpoints.
- `manager_set_updated_at()` — trigger helper, not intended as a client RPC. Review its EXECUTE ACL and schema exposure; trigger invocation does not require granting clients direct execution.

The anonymous callable RPC inventory contains 16 total public functions in the schema, five of which are currently anon-executable. No function was invoked as part of this audit.

### Required remediation proposal (not applied)

1. Prepare a least-privilege SQL change to revoke direct table privileges from `anon` on all non-public-write tables, with explicit allowlisting for only the storefront operations that are intentionally public.
2. Revoke `TRUNCATE` from both `anon` and `authenticated` on application tables unless a documented operational requirement proves otherwise. RLS is not a substitute for this privilege.
3. Review `authenticated` table grants separately; grant only required SELECT/INSERT/UPDATE/DELETE operations, and avoid broad REFERENCES/TRIGGER/TRUNCATE privileges for application clients.
4. Review anonymous sequence USAGE and column-level grants against the actual storefront API requirements.
5. Restrict direct EXECUTE on trigger helper functions such as `manager_set_updated_at()`; retain only the minimum public RPC allowlist.
6. Verify all changes against the exact deployed PostgREST schema and application call graph in an isolated, explicitly approved environment. Regression-test checkout, catalog browsing, manager dashboard, order tracking, review submission, visitor counter, and admin sales statistics.
7. Because migration history is incomplete, do not execute a blanket GRANT/REVOKE migration until the authoritative baseline and exact role requirements are reconciled. No production ACL changes are authorized by this audit.

### Current release posture

Treat production database ACL hardening as a release blocker. Keep the security PR unmerged and production unchanged until a complete least-privilege matrix is reviewed, tested in an approved isolated environment, and accompanied by a forward/rollback plan. This report records findings only; it is not an executable migration.


## User-directed Midtrans test deferral — 2026-12-11

Midtrans integration and notification-callback testing are out of scope for this pass. No provider transaction or callback test was run. This is not a pass or evidence of callback compatibility. If Midtrans is re-enabled or its callback code is changed, schedule isolated tests for create-payment authentication and signed notification verification before release.
