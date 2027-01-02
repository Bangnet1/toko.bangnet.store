-- Restore reserved stock to the exact product variant when an order is released.
-- Keep this operation idempotent through store_orders.stock_released.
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

    -- Compatibility for older order snapshots without variant_id:
    -- recover a variant only when name + unit price identify exactly one.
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
      -- Legacy non-variant product snapshot.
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
