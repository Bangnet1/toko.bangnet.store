-- Restrict order creation to trusted backend callers.
-- The storefront checkout calls store_create_order only through the
-- authenticated payment Edge Function, which uses the service_role key.
-- Public catalog and voucher preview RPCs remain unchanged.

REVOKE ALL ON FUNCTION public.store_create_order(text, text, jsonb, uuid, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.store_create_order(text, text, jsonb, uuid, text)
  TO service_role;
