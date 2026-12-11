# Stage 4 — Release Preparation & Recovery Runbook

Status: PREPARED, NOT RELEASE-APPROVED  
Branch: `security/critical-checkout-auth`  
Scope: documentation and preflight only. No production deployment, merge, database DDL/DML/ACL change, Supabase setting change, or secret rotation is authorized by this runbook.

## 1. Current release gate

**Do not release yet. Stage 3 remains incomplete.** The following must be closed and evidenced before a release can be approved:

- End-to-end tests for sign-in/sign-up, OAuth if enabled, checkout, post-login checkout continuation, payment-proof upload, customer order history, and admin order operations.
- Read-only review of production RLS, table/schema grants, function EXECUTE grants, and the known excessive `TRUNCATE` privileges.
- Reconcile production schema and migration history with repository migrations. The previously observed migration-ledger drift (40 production entries versus 7 repository migrations) must be explained before any migration is considered.
- Review the live Supabase security advisor findings below and decide/remediate them in a separately reviewed migration or settings change:
  - `store_get_trending_categories()` and `store_get_trending_products()` are SECURITY DEFINER functions callable by anon and authenticated.
  - Leaked-password protection is disabled.
  - `store_order_tracking_limits` has RLS enabled but no policies (verify intended access model).
- Verify admin dashboard compatibility with any proposed permission changes. Do not revoke grants until direct frontend usage and policies are mapped.

## 2. Verified preflight observations

Observed during Stage 4 preparation:

- Supabase project status: `ACTIVE_HEALTHY`; PostgreSQL 17.
- Security and performance advisors were read only. Findings are recorded above and in the release gate; no advisor remediation was applied.
- Latest known CI for commit `45b5890e15cb0f33d156fd45241b489e65346c75`:
  - Edge Function Unit Tests: success (run 48763980163).
  - Build Bangnet Store: success (run 48763980239).
- Build workflow uses Node.js 20 and runs `npm install` then `npm run build`.
- Frontend build variables are `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`. These are browser-visible public configuration values; never put service-role keys, Supabase secret keys, or payment-provider secrets in `VITE_*` variables.
- `.env.example` contains only the project URL and a placeholder publishable/anon key.
- README describes Cloudflare Pages or Vercel as deployment options. No Wrangler config was found at the repository root; confirm the actual production hosting target and its build settings in the hosting dashboard before any release.
- Store payment flow remains manual QRIS; do not enable Midtrans as part of this release without a separate product decision and test plan.

## 3. Release sequence (only after Stage 3 passes and explicit approval)

1. Freeze unrelated changes and identify the exact reviewed commit SHA and PR diff.
2. Confirm the actual frontend host, production branch, build command `npm run build`, output directory `dist`, Node.js version 20, and required public environment variables.
3. Confirm Supabase project reference, Edge Function names, required function secrets, Storage bucket privacy, Auth redirect URLs, and production domain allowlists. Read/compare settings only during preparation; do not modify them here.
4. Review all migration files in order against the production migration ledger. Stop on any unexplained drift. Do not apply a migration as part of this runbook.
5. Obtain a separate, explicit production approval naming the exact commit, functions, migrations/settings (if any), and permitted actions.
6. Deploy the frontend to the confirmed host using its reviewed production workflow.
7. Deploy only the approved Edge Functions, one at a time, from the same reviewed commit. Do not deploy all functions indiscriminately.
8. Run post-deploy smoke tests: storefront/catalogue, account registration/login, checkout redirect and cart retention, manual QRIS order creation, proof upload ownership/type/size checks, customer order visibility, and admin order handling.
9. Monitor frontend build/deployment logs, Supabase Edge Function logs, Auth errors, Storage upload errors, and order/payment status consistency.
10. Record deployment IDs, commit SHA, function versions, test evidence, and operator/time in the release record.

## 4. Recovery / rollback procedure

### Frontend
- Stop further releases and capture the failing deployment ID and error evidence.
- Restore the last known-good frontend deployment using the confirmed hosting provider's deployment rollback/instant rollback feature.
- Verify the restored domain, catalogue, login, checkout entry point, and browser console.
- Do not change DNS or environment variables during incident response unless separately approved.

### Supabase Edge Functions
- Stop deploying additional functions.
- Identify the exact function(s) and commit that introduced the regression.
- Redeploy the last known-good function source/version for only the affected function, using the approved Supabase deployment process.
- Verify function logs and the affected user journey. Never paste service-role or provider secrets into logs, tickets, or chat.

### Database and Storage
- This release plan includes no database migration, ACL change, RLS change, Storage policy change, or destructive data operation.
- If a future approved release includes database changes, use a separately reviewed forward-fix/rollback plan that accounts for data compatibility. Do not assume a schema rollback is safe after writes have occurred.
- Never delete customer orders, payment proofs, products, stock records, or customer data as a rollback shortcut.

## 5. Stop conditions

Abort the release and retain the current production version if any of these occur:

- Stage 3 evidence is incomplete or a critical security finding remains unexplained.
- Production schema/migration drift is unresolved.
- CI fails, build output differs from the reviewed commit, or required configuration is missing.
- Customer ownership, order totals, stock, payment status, or proof-file access behaves unexpectedly.
- Any request would require an unapproved production database, Auth, Storage, Edge Function, hosting, or DNS change.

## 6. Current authorization boundary

This document is a preparation artifact only. It does not authorize merging PR #1, deploying frontend or Edge Functions, applying migrations, changing Supabase settings/permissions, or changing production data.
