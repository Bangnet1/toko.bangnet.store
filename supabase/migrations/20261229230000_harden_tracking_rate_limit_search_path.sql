-- Harden the SECURITY DEFINER tracking rate-limit RPC search path.
-- All referenced relations in the function body are schema-qualified.
ALTER FUNCTION public.store_check_tracking_rate_limit(text)
  SET search_path = '';
