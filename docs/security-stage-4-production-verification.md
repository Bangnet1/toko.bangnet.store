# Stage 4 — Production security verification

Status: read-only production audit completed; remediation candidates identified.
No production database, Auth setting, Edge Function, storage policy, customer data, order, stock, or deployment was changed.

## Scope
- Supabase Security Advisor.
- RLS flags and public-schema policies.
- Public-schema function definitions and EXECUTE privileges.
- Storage object policies.
- Deployed Edge Function versions and source.
- Applied migration history.

## Findings

### Critical — production payment-proof upload is still the pre-hardening implementation
Deployed `store-upload-payment-proof` is version 1 with `verify_jwt=false`. Its source does not require a Bearer token or call Supabase Auth to verify the caller. It authorizes upload using order code plus phone number, accepts MIME metadata and a 5 MB size check, and writes with the service role. It does not contain the Stage 2 protections prepared on the security branch: verified signed-in user, ownership check against customer_user_id, file-signature inspection, request-body bound, no-existing-proof guard, and conditional/race-safe order update.

Impact: an unauthenticated caller who obtains the order code and matching phone number may submit a proof; MIME spoofing and race/replacement conditions are not fully addressed by the deployed code.

Prepared on the security branch: the Stage 2 implementation requires a verified Bearer session, checks order ownership, bounds multipart bytes, validates file signatures, rejects duplicate proof uploads, checks the private bucket, and uses a conditional update with cleanup on failure. It is not deployed. Required before release: verify the private bucket and test ownership, invalid file signatures, duplicate uploads, and concurrent requests.

### High — deployed Midtrans checkout endpoint does not enforce login
Deployed `midtrans` is version 13 with `verify_jwt=false`. Its `createPayment` handler treats Authorization as optional. If a Bearer token is supplied it verifies it with `auth.getUser`, but if no token is supplied it continues with `customerUserId = null` and can create an order through the service-role RPC.

Impact: the frontend redirect-to-login can be bypassed by calling the Edge Function directly. This does not necessarily let a caller impersonate a customer, but it bypasses the requested sign-in-before-checkout rule and creates unlinked orders.

Prepared on the security branch: the create-payment path now requires a valid Bearer token and derives customer_user_id from auth.getUser. The signed Midtrans notification callback remains a separate signature-verified unauthenticated path. This code is not deployed; test callback behavior independently before release.

### High — order-status endpoint returns fulfillment delivery data to phone/code-only callers
Deployed `store-order-status` version 6 has `verify_jwt=false`. It accepts an order code and phone number and returns fulfillment rows including `delivery_data` and notes. A valid Bearer token only bypasses the anonymous IP rate limit; the code does not compare the authenticated user ID with the order's `customer_user_id`.

Impact: digital delivery credentials can be disclosed to anyone who can obtain the matching order code and phone number. Authenticated users are not bound to the order they request.

Branch remediation: the endpoint verifies any supplied customer Bearer token, checks `customer_user_id` for account-linked orders, and returns `delivery_data`/notes only to the verified owner. Legacy unlinked orders retain non-sensitive tracking but receive null delivery secrets. All anonymous tracking requests are rate-limited, including successful lookups, so valid order-code/phone pairs cannot bypass the IP request budget. Production still runs version 6; deployment remains pending explicit approval.

### Medium — public database grants remain broader than required
The live database still shows anonymous and authenticated TRUNCATE and broad DML grants on several public tables, including products, categories, store_orders, store_product_reviews, store_settings and sales_orders. RLS is enabled, but RLS does not protect TRUNCATE. The Stage 3 migration `202612110006_harden_public_api_privileges.sql` is not present in the applied migration history.

Impact: the Stage 3 ACL protections are prepared but not active in production.

Required remediation: review and explicitly authorize the Stage 3 migration before applying it. Re-check storefront checkout compatibility and admin writes after application.

### Medium — public trending SECURITY DEFINER functions
`store_get_trending_categories()` and `store_get_trending_products()` are executable by anon/authenticated and run as SECURITY DEFINER. Their current definitions return aggregate category/product sales counts and are used by the storefront. Their function search_path is still `public` in production.

Required remediation: keep callable behavior until the storefront dependency is safely replaced; apply the prepared hardened search_path migration only after approval, and consider moving the aggregate endpoints to a constrained implementation.

### Low / configuration — leaked-password protection disabled
Supabase Security Advisor reports leaked-password protection disabled. This is an Auth dashboard setting and was not changed.

Required remediation: enable after reviewing user sign-in impact and communicating any password reset requirements.

## Positive controls observed
- All nine inspected public tables have RLS enabled.
- Admin table policies restrict writes to the configured admin email.
- `store-verify-qris` verifies the caller through Supabase Auth and checks the admin email before marking manual QRIS payments paid.
- `store-admin-fulfill` verifies the user through Supabase Auth and checks the admin email before writing fulfillment data.
- `store-customer-orders` has gateway JWT verification enabled and confirms the account still exists before querying orders scoped by customer_user_id.
- `store_order_tracking_limits` has no RLS policy and is intended to remain server-only.
- The storage policy for payment proofs allows public INSERT only into the `payment-proofs/orders` path with image extensions; admin-only SELECT/DELETE policies exist for proofs.

## Applied migration verification
The live migration history does not include `202612110006_harden_public_api_privileges`. Therefore Stage 3's ACL migration has not been applied to production.

## Release-blocking repository migration hazards
A branch review found two migration-management hazards that must be resolved before any migration batch is proposed:

1. The branch previously contained two different SQL files with the same version prefix `202612110006`. The redundant `202612110006_stage3_harden_storefront_grants.sql` was removed from the security branch; retain only `202612110006_harden_public_api_privileges.sql`. Confirm the final migration directory has unique version prefixes before using the CLI.
2. The branch still contains `202612110005_retire_legacy_manager.sql`, which drops 24 legacy Manager tables and associated triggers/functions. This is destructive and unrelated to the current security fixes. It has NOT been applied or modified. Do not merge/apply this migration as part of the security release. It requires a separate, explicit decision and a separately reviewed data-retention/backup/rollback plan.

The branch was 69 commits ahead of `main` and has no behind commits at the time of review. PR #1 remains open and draft. The PR includes multiple earlier changes as well as security changes; review the complete PR diff rather than assuming it contains only the latest Stage 4 work.

## Safe next sequence
1. Run targeted unit tests for payment-proof ownership, bounded upload and signature checks, plus order-status delivery-data disclosure and anonymous rate-limit behavior.
2. **Deferred by user:** skip Midtrans integration/callback testing for this pass. Do not treat it as passed; keep it as an explicit pre-release test gate if Midtrans is ever re-enabled or its callback path is changed.
3. Review and approve the Stage 3 ACL migration separately.
4. Run full tests, Edge Function type checks, and storefront build on the security branch.
5. Request explicit approval before any production deployment, migration application, or Auth configuration change.

## CI status
The earlier code-bearing commit was validated by GitHub Actions runs `48767335705` (Edge Function Unit Tests) and `48767335717` (Build Bangnet Store). A fresh CI run on the current PR head `27bfd8beb348f2fdbb65116ab7092ae23828590a` also completed successfully for both workflows: Edge Function Unit Tests and Build Bangnet Store. The storefront source confirms the Midtrans selector and redirect are absent from the active checkout UI; manual QRIS is the only checkout path. Midtrans integration/callback tests remain explicitly DEFERRED at the user's request and are not counted as passed. These CI results do not validate production behavior or authorize deployment.

## Production safety
This audit was read-only. No production DDL/DML/ACL changes, migration applications, Edge Function deployments, Auth setting changes, PR merge, or customer/order/stock changes were performed.


## User-directed test scope update — 2026-12-11

Midtrans integration testing is intentionally deferred at the user's request. No Midtrans transaction, callback simulation, or provider-side action was performed. This is a skipped test, not a passing result. The current storefront checkout remains manual QRIS; keep Midtrans disabled for new checkouts. If Midtrans is reintroduced or the callback path is changed, test authenticated create-payment rejection/acceptance and signature-verified notifications in an isolated environment before release.

## Full pull-request diff review — 2026-12-11

A file-by-file review of all 25 changed paths in PR #1 was completed. The review covered the storefront checkout/auth changes, all three Edge Functions, shared authorization/upload helpers and tests, the CI workflow, documentation, and five SQL migrations.

### Reviewed change groups

- **Storefront (src/App.tsx):** checkout entry from the cart redirects signed-out customers to login/register; the checkout intent is retained through authentication; successful login resumes checkout. The active checkout UI and request payload use manual QRIS only. The visual storefront layout is not broadly redesigned by this patch.
- **Edge Functions:** midtrans now requires a verified account for order creation and routes new orders to manual QRIS; store-upload-payment-proof requires a verified account, linked order ownership, a pending manual-QRIS order, bounded multipart input, file-signature validation, private storage, and conditional order update; store-order-status checks account ownership before disclosing fulfillment credentials and rate-limits anonymous requests, including successful lookups.
- **Shared helpers/tests:** five focused test files cover bounded request bodies, Bearer token extraction, file signatures, delivery-data ownership, and payment-proof ownership.
- **CI:** the workflow runs Deno shared-helper tests and type checks for the three security-sensitive Edge Functions. Current PR-head CI completed successfully for Edge Function Unit Tests and Build Bangnet Store.
- **SQL migrations:** 002 hardens the legacy sales-statistics RPC; 003 hardens function search paths; 004 adds PDF MIME support to the private payment-proof bucket; 006 narrows public API grants. Migration 005 is a separate destructive legacy-Manager retirement and is not part of an acceptable security-only release.

### Review findings / release boundaries

1. The checkout path is account-gated at the cart's startCheckout() entry point as well as in the payment handler. The cart is retained while the customer signs in, and checkout resumes after authentication.
2. The storefront no longer presents a Midtrans payment choice or Midtrans redirect path for new checkout. The server-side create-payment handler also routes new requests to manual QRIS even if a stale client sends a Midtrans payment-method value.
3. **Midtrans notification/callback behavior was not integration-tested**, per user direction. It remains DEFERRED, not passed. Do not treat the callback path as certified for reactivation or for handling newly enabled Midtrans traffic.
4. The order-status endpoint still permits limited phone/order-code tracking for legacy unlinked orders. It withholds delivery_data and internal notes for those orders. Account-linked orders require the matching authenticated account.
5. The payment-proof upload migration adds PDF to the bucket's allowed MIME types only when the bucket row has a non-null allowlist. Verify the actual private bucket configuration in an isolated environment before applying it; the deployed production bucket currently accepts JPEG/PNG/WEBP and does not yet list PDF.
6. Migration 003 alters the search paths of legacy Manager atomic RPCs, while migration 005 later drops those RPCs and the associated legacy Manager objects. This reinforces that migration 005 is not an incidental security migration: it is a separate application retirement and must be excluded from any security release unless separately approved.
7. The SQL migrations are not approved for execution. Production migration-ledger/schema drift remains unresolved; do not apply these migrations to production or to a production-like staging database until the authoritative migration history is reconciled.
8. The CI workflows are unit/type/build checks only. No browser end-to-end, isolated Supabase staging, Storage policy, payment-proof upload, order ownership, stock/fulfillment, or admin regression test has been run in this pass.

### Conclusion

The reviewed source changes are coherent with the stated security objectives at code-review level, and the current PR-head unit/type/build checks pass. This is **not** a production security sign-off. PR #1 remains draft and must not be merged as-is while the destructive migration, broad 71-commit scope, migration-history drift, and missing staging evidence remain unresolved. No production action was taken during this review.
