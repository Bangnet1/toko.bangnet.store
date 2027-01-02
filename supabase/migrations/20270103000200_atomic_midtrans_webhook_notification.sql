-- Apply legacy Midtrans webhook transitions atomically with stock release.
-- This migration is proposed only; do not apply to production until reviewed and tested.

CREATE OR REPLACE FUNCTION public.store_apply_midtrans_notification(
  p_midtrans_order_id text,
  p_amount numeric,
  p_status_code text,
  p_transaction_status text,
  p_fraud_status text DEFAULT '',
  p_payment_type text DEFAULT NULL,
  p_paid_at timestamptz DEFAULT now()
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.store_orders%rowtype;
  v_trx text := lower(coalesce(p_transaction_status, ''));
  v_fraud text := lower(coalesce(p_fraud_status, ''));
  v_next_status text;
BEGIN
  IF p_midtrans_order_id IS NULL OR btrim(p_midtrans_order_id) = '' THEN
    RAISE EXCEPTION 'ID transaksi Midtrans wajib diisi';
  END IF;
  IF p_amount IS NULL OR p_amount < 0 OR p_amount <> trunc(p_amount) THEN
    RAISE EXCEPTION 'Nominal pembayaran tidak valid';
  END IF;

  SELECT *
  INTO v_order
  FROM public.store_orders
  WHERE midtrans_order_id = btrim(p_midtrans_order_id)
    AND (payment_provider IS NULL OR payment_provider = 'midtrans')
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan Midtrans tidak ditemukan';
  END IF;
  IF p_amount <> v_order.total_amount THEN
    RAISE EXCEPTION 'Nominal pembayaran tidak cocok';
  END IF;

  -- Preserve the existing Midtrans interpretation of settlement/capture,
  -- expiry, refund, pending, deny and cancel notifications.
  IF p_status_code = '200'
     AND ((v_trx = 'settlement' AND (v_fraud = '' OR v_fraud = 'accept'))
       OR (v_trx = 'capture' AND v_fraud = 'accept')) THEN
    IF v_order.status = 'paid' THEN
      RETURN 'unchanged';
    END IF;
    IF v_order.status IN ('cancelled', 'expired', 'failed', 'refunded')
       OR v_order.stock_released THEN
      RETURN 'late_payment_requires_reconciliation';
    END IF;
    IF v_order.status <> 'pending' THEN
      RETURN 'unchanged';
    END IF;

    UPDATE public.store_orders
    SET status = 'paid',
        payment_type = coalesce(nullif(p_payment_type, ''), payment_type),
        payment_status = v_trx,
        payment_status_code = p_status_code,
        paid_at = coalesce(p_paid_at, now()),
        fulfillment_status = 'pending',
        updated_at = now()
    WHERE id = v_order.id;
    RETURN 'paid';
  END IF;

  IF v_trx = 'expire' THEN
    IF v_order.status <> 'pending' OR v_order.stock_released THEN
      RETURN 'unchanged';
    END IF;
    UPDATE public.store_orders
    SET status = 'expired',
        payment_type = coalesce(nullif(p_payment_type, ''), payment_type),
        payment_status = v_trx,
        payment_status_code = p_status_code,
        updated_at = now()
    WHERE id = v_order.id;
    -- The nested stock release shares this transaction; any failure rolls
    -- back the status update as well.
    PERFORM public.store_release_order_stock(v_order.id);
    RETURN 'expired';
  END IF;

  IF v_trx = 'refund' THEN
    IF v_order.status <> 'paid' THEN
      RETURN 'unchanged';
    END IF;
    UPDATE public.store_orders
    SET status = 'refunded',
        payment_type = coalesce(nullif(p_payment_type, ''), payment_type),
        payment_status = v_trx,
        payment_status_code = p_status_code,
        updated_at = now()
    WHERE id = v_order.id;
    RETURN 'refunded';
  END IF;

  IF v_trx IN ('pending', 'deny', 'cancel') THEN
    IF v_order.status <> 'pending' OR v_order.stock_released THEN
      RETURN 'unchanged';
    END IF;
    UPDATE public.store_orders
    SET payment_type = coalesce(nullif(p_payment_type, ''), payment_type),
        payment_status = v_trx,
        payment_status_code = p_status_code,
        updated_at = now()
    WHERE id = v_order.id;
    RETURN 'pending';
  END IF;

  RETURN 'unchanged';
END;
$function$;

REVOKE ALL ON FUNCTION public.store_apply_midtrans_notification(text, numeric, text, text, text, text, timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.store_apply_midtrans_notification(text, numeric, text, text, text, text, timestamptz)
  TO service_role;
