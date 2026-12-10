# Bangnet Store

Modern digital-product storefront built with React, TypeScript, Vite, Tailwind CSS, Supabase and Midtrans Snap (Sandbox).

## Setup
1. Copy `.env.example` to `.env.local` and set the Supabase project URL and publishable/anon key.
2. Run `npm install`.
3. Run `npm run dev`.
4. Configure Supabase Edge Function secrets (see `docs/MIDTRANS.md`).
5. Deploy the frontend to Cloudflare Pages or Vercel with the same Vite environment variables.

## Backend
The Supabase project already contains the product catalogue. The migration `supabase/migrations/202612100001_storefront_orders_midtrans.sql` adds order storage and server-only checkout RPCs. The Edge Function `midtrans` creates Snap transactions and receives payment notifications.

## Security
Never expose Supabase service-role keys or Midtrans Server Key in frontend variables. Customer prices are recalculated from the database by the checkout RPC. Payment status is changed only by the verified Midtrans notification function.
