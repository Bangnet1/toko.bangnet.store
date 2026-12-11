# Security Stage 5 — Database ACL and RLS Review

Status: **audit and remediation preparation only**. This branch contains no production database changes and no deployable migration.

## Safety boundary
- Do not run DDL, DML, GRANT, REVOKE, ALTER ROLE, or migration commands against production as part of this stage.
- Do not apply or create a production migration until the production migration history has been reconciled with the repository. The live project previously showed 40 applied migration records while the repository contained only 7 SQL migration files.
- Do not change RLS policies or admin identity rules without a separate compatibility review.
- Preserve the storefront UI and checkout behavior. Manual QRIS remains the active payment flow; Midtrans tests remain deferred.
- The legacy Manager retirement migration is out of scope and must not be applied.

## Read-only production findings (2026-12-11)
Project: `wectusglyacjqtapyvpr` (`Toko.bangnet.store`).

1. RLS is enabled on all inspected public tables.
2. Effective privileges for `anon` and `authenticated` still include `TRUNCATE` on multiple public tables. RLS does not protect against TRUNCATE.
3. Both roles also have broad table-level DML grants on storefront tables. RLS policies currently constrain row access, but table privileges should still follow least privilege.
4. The current RLS policies show these intended access patterns:
   - `products`: public can read active products; admin-only authenticated insert/update/delete and full admin read.
   - `product_categories`: public read; admin-only authenticated writes.
   - `store_settings`: public read; admin-only authenticated update.
   - `store_product_reviews`: public read; authenticated insert only for the user's own paid order.
   - `sales_orders`: anonymous checkout INSERT is explicitly allowed; admin-only authenticated read/write.
   - `store_orders`: admin-only authenticated read/update; no anonymous RLS policy was found.
   - `store_fulfillments`: admin-only authenticated SELECT.
   - `store_order_tracking_limits`: no browser-role policy or grants; intended server-only table.
5. Product/category sequences currently expose privileges to browser roles; sequence access should be reviewed alongside table INSERT requirements.
6. `pink_pig_scores` appears to be a separate public scoring feature. It has public INSERT/SELECT policies, so its operational requirements must be reviewed independently; do not modify it as part of the storefront ACL change.
7. Admin RLS authorization currently checks the configured admin email in JWT claims. Keep it unchanged in this stage; moving to a role/claim model requires coordinated auth and admin-app testing.

## Proposed least-privilege target (not applied)
- Remove `TRUNCATE` from `anon` and `authenticated` on exposed public tables.
- Remove anonymous write privileges from storefront administration tables while preserving public SELECT where the storefront needs it.
- Preserve anonymous `sales_orders` INSERT only if the legacy public checkout path is still in use; verify that path before any REVOKE.
- Keep authenticated admin DML grants required by the admin dashboard, with RLS continuing to enforce the admin identity.
- Keep `store_fulfillments` authenticated SELECT only for the admin path.
- Keep `store_order_tracking_limits` inaccessible to browser roles.
- Restrict sequence privileges only after confirming which tables use identity/serial sequences and whether browser-role INSERT is still required.
- Preserve service-role access for trusted Edge Functions.

## Required verification before any migration
1. Reconcile all live migration versions with repository SQL files and determine the canonical migration sequence.
2. Inspect current storefront and admin source at the exact release commit for direct table operations and RPC calls.
3. Verify every intended anonymous INSERT path, especially legacy `sales_orders` checkout.
4. Confirm authenticated admin product/category/order/settings/fulfillment workflows still have required grants and RLS policies.
5. Prepare a reversible migration with explicit precondition and postcondition assertions.
6. Run it only in an explicitly authorized non-production environment, then test anonymous browsing, checkout, admin CRUD, order fulfillment, and reports.
7. Obtain separate explicit authorization before any production migration.

## Supplementary read-only checks\nA second script, `scripts/security/stage-5-acl-deep-audit.sql`, adds catalog-only inspection for role memberships, default privileges, function/procedure EXECUTE grants and SECURITY DEFINER flags, view definitions, and sequence ownership dependencies. It contains SELECT statements only and does not change database state. Review its output together with the primary audit before drafting any ACL migration.\n\n## Current stage result
The read-only audit confirms that the privilege surface is broader than required. This branch deliberately records the findings and a safe audit query only; it does not contain a migration because migration-history drift makes an immediately executable migration unsafe.
