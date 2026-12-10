# Midtrans Sandbox Setup

1. Create/use a Midtrans Sandbox merchant account and copy the **Sandbox Server Key** from the merchant dashboard.
2. In Supabase Dashboard → Edge Functions → Secrets, add:
   - `MIDTRANS_SERVER_KEY`: sandbox server key (secret; never prefix with VITE_).
   - `MIDTRANS_IS_PRODUCTION`: `false`.
   - `STORE_FINISH_URL`: public storefront return URL, e.g. `https://<your-domain>/`.
3. Deploy the Edge Function named `midtrans` from `supabase/functions/midtrans/index.ts`.
4. In Midtrans Sandbox → Settings → Configuration, set Payment Notification URL to `https://wectusglyacjqtapyvpr.supabase.co/functions/v1/midtrans/notification`.
5. Test success, pending, expiry and cancellation using Midtrans Sandbox test instruments.

The function verifies the notification signature using SHA-512(order_id + status_code + gross_amount + Server Key) and checks the amount against the stored order. It uses the Supabase service role only on the server. Do not expose either secret in frontend code or GitHub.

Switch to production only after sandbox verification, by replacing the Server Key and setting `MIDTRANS_IS_PRODUCTION=true`; also update the notification URL if needed.
