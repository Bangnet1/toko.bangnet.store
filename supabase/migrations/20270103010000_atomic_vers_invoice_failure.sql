-- Make a definite VERS invoice-creation rejection and stock restoration atomic.
-- Network/timeout outcomes must not call this RPC because the gateway may have
-- created an invoice even when the caller did not receive the response.

CREATE OR REPLACE FUNCTION public.store_fail_vers_order_creation(p_order_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.store_orders%rowtype;
BEGIN
  IF p_order_id IS NULL THEN
    RAISE EXCEPTION 'ID pesanan wajib diisi';
  END IF;

  SELECT * INTO v_order
  FROM public.store_orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  IF v_order.payment_provider IS NOT NULL
     AND v_order.payment_provider <> 'vers_payment' THEN
    RAISE EXCEPTION 'Provider pembayaran pesanan tidak sesuai';
  END IF;

  IF v_order.status <> 'pending' OR v_order.stock_released THEN
    RETURN 'unchanged';
  END IF;

  UPDATE public.store_orders
  SET status = 'failed',
      payment_status = 'create_failed',
      updated_at = now()
  WHERE id = v_order.id;

  -- Same transaction: if variant resolution or stock restoration fails,
  -- the status update above is rolled back as well.
  PERFORM public.store_release_order_stock(v_order.id);
  RETURN 'failed';
END;
$function$;

REVOKE ALL ON FUNCTION public.store_fail_vers_order_creation(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.store_fail_vers_order_creation(uuid) TO service_role;
