# Deployment checklist

## Frontend
- Set `VITE_SUPABASE_URL=https://wectusglyacjqtapyvpr.supabase.co`.
- Set `VITE_SUPABASE_ANON_KEY` to the project's publishable/anon key in the hosting provider's environment settings.
- Build command: `npm run build`; output directory: `dist`.
- Configure SPA fallback so unknown paths serve `index.html`.

## Supabase
- Project: `wectusglyacjqtapyvpr`.
- Edge Function `midtrans` is deployed. Add secrets in Supabase Dashboard → Edge Functions → Secrets:
  - `MIDTRANS_SERVER_KEY` = your Midtrans Sandbox Server Key.
  - `MIDTRANS_IS_PRODUCTION` = `false`.
  - `STORE_FINISH_URL` = storefront URL after payment.
- Configure Midtrans Sandbox Payment Notification URL:
  `https://wectusglyacjqtapyvpr.supabase.co/functions/v1/midtrans/notification`.
- Admin sign-in uses Supabase Auth and the currently configured admin email policy: `bangunwicaksono553@gmail.com`.

## Important
The Midtrans Server Key and Supabase service-role key must never be stored in GitHub, frontend environment variables, or source code. The checkout function recalculates prices from the database and verifies Midtrans notification signatures. Do not enable production until sandbox success, pending, expiry and cancellation flows have all been tested.
