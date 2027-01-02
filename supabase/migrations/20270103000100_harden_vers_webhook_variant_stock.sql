-- Harden VERS order stock release for products with variants.
-- This migration is intentionally not applied to production by this PR.
CREATE OR REPLACE FUNCTION public.store_release_order_stock(p_order_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.store_orders%rowtype;
  v_item jsonb;
  v_email text;
  v_product_id bigint;
  v_qty integer;
  v_variant_id text;
  v_variant_name text;
  v_unit_price bigint;
  v_match_count integer;
BEGIN
  v_email := lower(coalesce(auth.jwt() ->> 'email', ''));
  IF auth.uid() IS NOT NULL AND v_email <> 'bangunwicaksono553@gmail.com' THEN
    RAISE EXCEPTION 'Akses ditolak: hanya administrator toko yang dapat membatalkan pesanan';
  END IF;

  SELECT * INTO v_order
  FROM public.store_orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND OR v_order.stock_released OR v_order.status = 'paid' THEN
    RETURN false;
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_order.items)
  LOOP
    v_product_id := (v_item->>'product_id')::bigint;
    v_qty := greatest(1, coalesce((v_item->>'quantity')::integer, 1));
    v_variant_id := nullif(v_item->>'variant_id', '');
    v_variant_name := nullif(v_item->>'variant_name', '');
    v_unit_price := nullif(v_item->>'unit_price', '')::bigint;

    -- Older order snapshots may not contain variant_id. Resolve only a unique
    -- match by variant name + unit price; otherwise fail closed and roll back.
    IF v_variant_id IS NULL THEN
      SELECT count(*), min(x.value->>'id')
      INTO v_match_count, v_variant_id
      FROM public.products p,
           LATERAL jsonb_array_elements(coalesce(p.variants, '[]'::jsonb)) x(value)
      WHERE p.id = v_product_id
        AND jsonb_array_length(coalesce(p.variants, '[]'::jsonb)) > 0
        AND (v_variant_name IS NULL OR x.value->>'name' = v_variant_name)
        AND (v_unit_price IS NULL OR (x.value->>'price')::bigint = v_unit_price);

      IF v_match_count > 1 THEN
        RAISE EXCEPTION 'Varian pesanan tidak dapat dikenali secara unik untuk produk %', v_product_id;
      END IF;
    END IF;

    IF v_variant_id IS NOT NULL THEN
      UPDATE public.products p
      SET variants = (
        SELECT jsonb_agg(
          CASE
            WHEN x.value->>'id' = v_variant_id THEN
              jsonb_set(
                x.value,
                '{stock}',
                to_jsonb(greatest(0, coalesce((x.value->>'stock')::integer, 0) + v_qty)),
                true
              )
            ELSE x.value
          END
          ORDER BY x.ordinality
        )
        FROM jsonb_array_elements(coalesce(p.variants, '[]'::jsonb))
             WITH ORDINALITY AS x(value, ordinality)
      ),
      updated_at = now()
      WHERE p.id = v_product_id
        AND EXISTS (
          SELECT 1
          FROM jsonb_array_elements(coalesce(p.variants, '[]'::jsonb)) x(value)
          WHERE x.value->>'id' = v_variant_id
        );

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Varian % tidak ditemukan untuk produk %', v_variant_id, v_product_id;
      END IF;

      UPDATE public.products p
      SET stock = (
        SELECT coalesce(sum((x.value->>'stock')::integer), 0)
        FROM jsonb_array_elements(coalesce(p.variants, '[]'::jsonb)) x(value)
      ),
      updated_at = now()
      WHERE p.id = v_product_id;
    ELSE
      UPDATE public.products
      SET stock = stock + v_qty,
          updated_at = now()
      WHERE id = v_product_id
        AND jsonb_array_length(coalesce(variants, '[]'::jsonb)) = 0;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Produk % memiliki varian tetapi varian pesanan tidak dapat diidentifikasi', v_product_id;
      END IF;
    END IF;
  END LOOP;

  UPDATE public.store_orders
  SET stock_released = true,
      updated_at = now()
  WHERE id = p_order_id;

  RETURN true;
END;
$function$;


-- Apply VERS notification status changes and stock release in one database transaction.
-- The Edge Function calls this with the service-role client after validating the HMAC.
CREATE OR REPLACE FUNCTION public.store_apply_vers_notification(
  p_order_code text,
  p_status text,
  p_amount numeric,
  p_paid_at timestamptz DEFAULT now()
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.store_orders%rowtype;
  v_next_status text;
BEGIN
  IF p_order_code IS NULL OR btrim(p_order_code) = '' THEN
    RAISE EXCEPTION 'Kode pesanan wajib diisi';
  END IF;
  IF p_amount IS NULL OR p_amount < 0 OR p_amount <> trunc(p_amount) THEN
    RAISE EXCEPTION 'Nominal pembayaran tidak valid';
  END IF;
  IF lower(coalesce(p_status, '')) NOT IN ('paid', 'expired', 'failed', 'cancelled', 'canceled') THEN
    RAISE EXCEPTION 'Status pembayaran tidak didukung';
  END IF;

  SELECT * INTO v_order
  FROM public.store_orders
  WHERE order_code = upper(btrim(p_order_code))
    AND payment_provider = 'vers_payment'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan VERS tidak ditemukan';
  END IF;
  IF p_amount <> v_order.total_amount THEN
    RAISE EXCEPTION 'Nominal pembayaran tidak cocok';
  END IF;

  IF v_order.status IN ('paid', 'cancelled') OR v_order.stock_released THEN
    RETURN 'unchanged';
  END IF;
  IF v_order.status <> 'pending' THEN
    RETURN 'unchanged';
  END IF;

  IF lower(p_status) = 'paid' THEN
    UPDATE public.store_orders
    SET status = 'paid',
        payment_status = 'paid',
        payment_status_code = 'paid',
        paid_at = coalesce(p_paid_at, now()),
        fulfillment_status = 'pending',
        updated_at = now()
    WHERE id = v_order.id;
    RETURN 'paid';
  END IF;

  v_next_status := CASE WHEN lower(p_status) = 'expired' THEN 'expired' ELSE 'failed' END;
  UPDATE public.store_orders
  SET status = v_next_status,
      payment_status = lower(p_status),
      updated_at = now()
  WHERE id = v_order.id;

  -- Nested call shares this transaction; a stock restoration error rolls back
  -- both the status change and every stock update.
  PERFORM public.store_release_order_stock(v_order.id);
  RETURN v_next_status;
END;
$function$;

REVOKE ALL ON FUNCTION public.store_apply_vers_notification(text, text, numeric, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.store_apply_vers_notification(text, text, numeric, timestamptz) TO service_role;


-- Cancel a customer's pending order and restore its stock atomically.
-- The Edge Function authenticates the customer; this service-role-only RPC
-- independently verifies that the supplied customer owns the locked order.
CREATE OR REPLACE FUNCTION public.store_cancel_pending_order(
  p_order_code text,
  p_customer_user_id uuid
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.store_orders%rowtype;
BEGIN
  IF p_order_code IS NULL OR btrim(p_order_code) = '' OR p_customer_user_id IS NULL THEN
    RAISE EXCEPTION 'Data pembatalan tidak lengkap';
  END IF;

  SELECT * INTO v_order
  FROM public.store_orders
  WHERE order_code = upper(btrim(p_order_code))
  FOR UPDATE;

  IF NOT FOUND OR v_order.customer_user_id IS DISTINCT FROM p_customer_user_id THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  IF v_order.status <> 'pending' OR v_order.stock_released THEN
    RETURN 'unchanged';
  END IF;

  UPDATE public.store_orders
  SET status = 'cancelled',
      payment_status = 'cancelled',
      payment_status_code = 'cancelled',
      updated_at = now()
  WHERE id = v_order.id;

  -- This call is in the same transaction. Any variant/product stock error
  -- rolls back the cancellation status as well.
  PERFORM public.store_release_order_stock(v_order.id);
  RETURN 'cancelled';
END;
$function$;

REVOKE ALL ON FUNCTION public.store_cancel_pending_order(text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.store_cancel_pending_order(text, uuid) TO service_role;
