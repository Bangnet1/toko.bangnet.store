#!/usr/bin/env bash
set -euo pipefail

export PGHOST=127.0.0.1
export PGPORT=5432
export PGUSER=postgres
export PGPASSWORD=postgres
export PGDATABASE=postgres

ORDER_ID="dddddddd-dddd-4ddd-8ddd-dddddddddddd"
ACTOR_ID="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

psql -v ON_ERROR_STOP=1 <<SQL
INSERT INTO public.store_orders (id, status, items, fulfillment_status)
VALUES (
  '$ORDER_ID',
  'paid',
  '[{"name":"Concurrent A","quantity":1},{"name":"Concurrent B","quantity":1}]'::jsonb,
  NULL
);
SQL

fulfill_item() {
  local index="$1"
  local variant="$2"
  local name="$3"
  local code="$4"
  local sql
  sql="SET request.jwt.claim.role = 'service_role'; SELECT public.store_admin_save_fulfillment_atomic('$ORDER_ID', $index, jsonb_build_object('variant_id', '$variant', 'variant_name', '$name', 'duration_days', 14), NULL, '$name', 1, 14, 'manual', '$code', NULL, '$ACTOR_ID', false);"
  psql -v ON_ERROR_STOP=1 -X -q -c "$sql"
}

# Hold the target order lock briefly so both RPC sessions queue behind it.
# This makes lock contention deterministic instead of relying on scheduler timing.
psql -v ON_ERROR_STOP=1 -X -q -c "BEGIN; SELECT id FROM public.store_orders WHERE id = '$ORDER_ID' FOR UPDATE; SELECT pg_sleep(1); COMMIT;" >/tmp/fulfillment-lock.log 2>&1 &
lock_pid=$!
sleep 0.2

# Launch both calls while the blocker holds the order row lock.
fulfill_item 0 "concurrent-a" "Concurrent A" "DATA-A" > /tmp/fulfillment-a.log 2>&1 &
pid_a=$!
fulfill_item 1 "concurrent-b" "Concurrent B" "DATA-B" > /tmp/fulfillment-b.log 2>&1 &
pid_b=$!
wait "$lock_pid"

status=0
wait "$pid_a" || status=1
wait "$pid_b" || status=1
if [[ "$status" -ne 0 ]]; then
  cat /tmp/fulfillment-a.log /tmp/fulfillment-b.log
  exit 1
fi

psql -v ON_ERROR_STOP=1 <<SQL
DO \$\$
DECLARE
  v_items jsonb;
  v_status text;
  v_count integer;
BEGIN
  SELECT items, fulfillment_status
    INTO v_items, v_status
    FROM public.store_orders
   WHERE id = '$ORDER_ID';

  SELECT count(*) INTO v_count
    FROM public.store_fulfillments
   WHERE order_id = '$ORDER_ID';

  IF v_items -> 0 ->> 'variant_id' <> 'concurrent-a'
     OR v_items -> 1 ->> 'variant_id' <> 'concurrent-b' THEN
    RAISE EXCEPTION 'Concurrent item patches were lost: %', v_items;
  END IF;
  IF v_status <> 'delivered' OR v_count <> 2 THEN
    RAISE EXCEPTION 'Unexpected concurrent fulfillment state: status %, count %', v_status, v_count;
  END IF;
END
\$\$;
SQL

echo "Concurrent fulfillment test passed: both item patches and both fulfillment rows persisted."
