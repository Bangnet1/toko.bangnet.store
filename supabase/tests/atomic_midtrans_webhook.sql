\set ON_ERROR_STOP on

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE TABLE public.store_orders (
  id uuid PRIMARY KEY,
  midtrans_order_id text UNIQUE NOT NULL,
  payment_provider text,
  total_amount numeric NOT NULL,
  status text NOT NULL,
  stock_released boolean NOT NULL DEFAULT false,
  payment_type text,
  payment_status text,
  payment_status_code text,
  paid_at timestamptz,
  fulfillment_status text,
  updated_at timestamptz
);

-- Isolated stub: record that the production stock-release function was invoked,
-- without touching any real product or order data.
CREATE FUNCTION public.store_release_order_stock(p_order_id uuid)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.store_orders SET stock_released = true WHERE id = p_order_id AND status <> 'paid';
  RETURN FOUND;
END $$;

\i supabase/migrations/20270103000200_atomic_midtrans_webhook_notification.sql

DO $$
DECLARE
  v text;
  v_id uuid;
BEGIN
  -- Valid settlement transitions pending -> paid.
  v_id := '00000000-0000-0000-0000-000000000001';
  INSERT INTO public.store_orders(id, midtrans_order_id, payment_provider, total_amount, status)
  VALUES (v_id, 'test-settlement', 'midtrans', 12000, 'pending');
  v := public.store_apply_midtrans_notification('test-settlement', 12000, '200', 'settlement', 'accept', 'bank_transfer');
  IF v <> 'paid' OR (SELECT status FROM public.store_orders WHERE id=v_id) <> 'paid'
    THEN RAISE EXCEPTION 'TEST FAILED: valid settlement'; END IF;

  -- Expiry changes status and releases stock in the same transaction.
  v_id := '00000000-0000-0000-0000-000000000002';
  INSERT INTO public.store_orders(id, midtrans_order_id, payment_provider, total_amount, status)
  VALUES (v_id, 'test-expire', 'midtrans', 15000, 'pending');
  v := public.store_apply_midtrans_notification('test-expire', 15000, '202', 'expire');
  IF v <> 'expired' OR NOT (SELECT stock_released FROM public.store_orders WHERE id=v_id)
    THEN RAISE EXCEPTION 'TEST FAILED: expiry and stock release'; END IF;

  -- Late settlement cannot resurrect an expired order.
  v := public.store_apply_midtrans_notification('test-expire', 15000, '200', 'settlement', 'accept');
  IF v <> 'late_payment_requires_reconciliation'
     OR (SELECT status FROM public.store_orders WHERE id='00000000-0000-0000-0000-000000000002') <> 'expired'
    THEN RAISE EXCEPTION 'TEST FAILED: late settlement guard'; END IF;

  -- VERS order is excluded.
  INSERT INTO public.store_orders(id, midtrans_order_id, payment_provider, total_amount, status)
  VALUES ('00000000-0000-0000-0000-000000000003', 'test-vers', 'vers_payment', 9000, 'pending');
  BEGIN
    PERFORM public.store_apply_midtrans_notification('test-vers', 9000, '200', 'settlement', 'accept');
    RAISE EXCEPTION 'TEST FAILED: VERS order unexpectedly accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'TEST FAILED: VERS order unexpectedly accepted' THEN RAISE; END IF;
  END;

  -- Amount mismatch is rejected.
  BEGIN
    PERFORM public.store_apply_midtrans_notification('test-settlement', 1, '200', 'settlement', 'accept');
    RAISE EXCEPTION 'TEST FAILED: amount mismatch unexpectedly accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'TEST FAILED: amount mismatch unexpectedly accepted' THEN RAISE; END IF;
  END;

  -- Refund only transitions an already-paid order; stock remains reserved.
  v := public.store_apply_midtrans_notification('test-settlement', 12000, '200', 'refund');
  IF v <> 'refunded'
     OR (SELECT status FROM public.store_orders WHERE id='00000000-0000-0000-0000-000000000001') <> 'refunded'
     OR (SELECT stock_released FROM public.store_orders WHERE id='00000000-0000-0000-0000-000000000001')
    THEN RAISE EXCEPTION 'TEST FAILED: refund transition'; END IF;

  -- Deny/cancel remain pending and do not release stock.
  INSERT INTO public.store_orders(id, midtrans_order_id, payment_provider, total_amount, status)
  VALUES ('00000000-0000-0000-0000-000000000004', 'test-deny', 'midtrans', 8000, 'pending');
  v := public.store_apply_midtrans_notification('test-deny', 8000, '202', 'deny');
  IF v <> 'pending'
     OR (SELECT status FROM public.store_orders WHERE id='00000000-0000-0000-0000-000000000004') <> 'pending'
     OR (SELECT stock_released FROM public.store_orders WHERE id='00000000-0000-0000-0000-000000000004')
    THEN RAISE EXCEPTION 'TEST FAILED: deny remains pending'; END IF;

  IF has_function_privilege('anon', 'public.store_apply_midtrans_notification(text,numeric,text,text,text,text,timestamptz)', 'EXECUTE')
    OR has_function_privilege('authenticated', 'public.store_apply_midtrans_notification(text,numeric,text,text,text,text,timestamptz)', 'EXECUTE')
    OR NOT has_function_privilege('service_role', 'public.store_apply_midtrans_notification(text,numeric,text,text,text,text,timestamptz)', 'EXECUTE')
    THEN RAISE EXCEPTION 'TEST FAILED: RPC execute privileges'; END IF;

  RAISE NOTICE 'ALL ATOMIC MIDTRANS RPC TESTS PASSED';
END $$;
