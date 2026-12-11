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
8. Confirm the storefront offers manual QRIS only; do not initiate a real Midtrans transaction.

## Order tracking authorization

1. A signed-in owner can track their own linked order.
2. A different signed-in account cannot track that linked order, even with the correct order code and phone; expect HTTP 403.
3. An anonymous request cannot track a linked order.
4. A legacy staging order with no customer_user_id can still be tracked using its historical order-code + phone flow.
5. Repeated failed lookups are rate-limited; successful tracking refreshes do not increment the failed-lookup counter.
6. Confirm normal 10-second tracking refresh does not lock out the customer.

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
