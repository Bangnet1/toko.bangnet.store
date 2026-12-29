\set ON_ERROR_STOP on
begin;

-- Disposable PostgreSQL schema for exercising the migration in CI.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role; end if;
end
$$;

create schema if not exists auth;
create or replace function auth.role()
returns text
language sql
stable
as $$
  select coalesce(current_setting('request.jwt.claim.role', true), '');
$$;

create table public.store_orders (
  id uuid primary key,
  order_code text,
  customer_name text,
  customer_phone text,
  status text not null,
  items jsonb not null,
  subtotal bigint,
  total_amount bigint,
  payment_provider text,
  midtrans_order_id text,
  midtrans_token text,
  payment_url text,
  payment_type text,
  payment_status text,
  payment_status_code text,
  paid_at timestamptz,
  stock_released boolean,
  created_at timestamptz,
  updated_at timestamptz,
  customer_user_id uuid,
  fulfillment_status text,
  payment_proof_path text,
  payment_proof_uploaded_at timestamptz,
  voucher_code text,
  discount_amount bigint
);

create table public.store_fulfillments (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.store_orders(id),
  item_index integer not null,
  product_id bigint,
  product_name text not null,
  quantity integer not null,
  duration_days integer not null,
  delivery_type text not null,
  delivery_data text not null,
  notes text,
  start_at timestamptz not null,
  expires_at timestamptz,
  delivered_at timestamptz not null,
  created_by uuid not null,
  updated_at timestamptz not null,
  unique (order_id, item_index)
);

\ir ../migrations/20261230010000_store_admin_fulfillment_atomic_rpc.sql

select set_config('request.jwt.claim.role', 'service_role', false);

insert into public.store_orders (
  id, order_code, customer_name, customer_phone, status, items,
  subtotal, total_amount, payment_provider, midtrans_order_id, midtrans_token,
  payment_url, payment_type, payment_status, payment_status_code, paid_at,
  stock_released, created_at, updated_at, customer_user_id, fulfillment_status,
  payment_proof_path, payment_proof_uploaded_at, voucher_code, discount_amount
) values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'ORD-SALES-KEEP-001', 'Customer Test', '081234567890', 'paid',
  '[{"name":"Item A","quantity":1},{"name":"Item B","quantity":1}]'::jsonb,
  150000, 145000, 'midtrans', 'MID-KEEP-001', 'TOKEN-KEEP-001',
  'https://payment.example/keep', 'qris', 'settlement', '200', now(),
  true, now(), now(), 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', null,
  'proof/keep.png', now(), 'VOUCHER-KEEP', 5000
);

do $$
declare
  v_result jsonb;
  v_start timestamptz;
  v_expiry timestamptz;
begin
  -- First item should leave the order partially delivered.
  v_result := public.store_admin_save_fulfillment_atomic(
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 0,
    '{"variant_id":"v-a","variant_name":"Varian A","duration_days":30}'::jsonb,
    null, 'Item A', 1, 30, 'voucher_code', 'CODE-A', null,
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false
  );
  if v_result ->> 'fulfillment_status' <> 'partially_delivered' then
    raise exception 'Expected partially_delivered after first item';
  end if;

  select start_at, expires_at into v_start, v_expiry
    from public.store_fulfillments
   where order_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and item_index = 0;

  -- Resend must preserve original activation and expiry timestamps.
  perform public.store_admin_save_fulfillment_atomic(
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 0,
    '{"variant_id":"v-a","variant_name":"Varian A","duration_days":30}'::jsonb,
    null, 'Item A', 1, 30, 'voucher_code', 'CODE-A-RESEND', null,
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', true
  );

  if not exists (
    select 1 from public.store_fulfillments
     where order_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
       and item_index = 0 and start_at = v_start and expires_at is not distinct from v_expiry
       and delivery_data = 'CODE-A-RESEND'
  ) then
    raise exception 'Resend did not preserve activation/expiry timestamps';
  end if;

  -- Second item must merge without overwriting first item's snapshot.
  v_result := public.store_admin_save_fulfillment_atomic(
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1,
    '{"variant_id":"v-b","variant_name":"Varian B","duration_days":0}'::jsonb,
    null, 'Item B', 1, 0, 'manual', 'DETAIL-B', null,
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false
  );
  if v_result ->> 'fulfillment_status' <> 'delivered' then
    raise exception 'Expected delivered after all items fulfilled';
  end if;

  if (select items -> 0 ->> 'variant_id' from public.store_orders
       where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') <> 'v-a'
     or (select items -> 1 ->> 'variant_id' from public.store_orders
       where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') <> 'v-b' then
    raise exception 'Per-item snapshot patch was not preserved';
  end if;
  if (select order_code <> 'ORD-SALES-KEEP-001'
       or customer_name <> 'Customer Test'
       or customer_phone <> '081234567890'
       or subtotal <> 150000
       or total_amount <> 145000
       or payment_provider <> 'midtrans'
       or midtrans_order_id <> 'MID-KEEP-001'
       or midtrans_token <> 'TOKEN-KEEP-001'
       or payment_url <> 'https://payment.example/keep'
       or payment_type <> 'qris'
       or payment_status <> 'settlement'
       or payment_status_code <> '200'
       or stock_released is distinct from true
       or payment_proof_path <> 'proof/keep.png'
       or voucher_code <> 'VOUCHER-KEEP'
       or discount_amount <> 5000
     from public.store_orders
     where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then
    raise exception 'Sales, payment, voucher, or stock fields were modified by fulfillment RPC';
  end if;


  -- Mismatched patch duration must be rejected.
  begin
    perform public.store_admin_save_fulfillment_atomic(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1,
      '{"duration_days":7}'::jsonb,
      null, 'Item B', 1, 30, 'manual', 'INVALID', null,
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false
    );
    raise exception 'Expected duration mismatch to be rejected';
  exception when sqlstate '22023' then
    null;
  end;
end
$$;

-- A non-paid order must be rejected.
insert into public.store_orders (id, status, items)
values ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'pending', '[{"name":"Pending"}]'::jsonb);

do $$
begin
  begin
    perform public.store_admin_save_fulfillment_atomic(
      'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 0,
      '{"duration_days":1}'::jsonb,
      null, 'Pending', 1, 1, 'manual', 'NOPE', null,
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false
    );
    raise exception 'Expected non-paid order to be rejected';
  exception when sqlstate '22023' then
    null;
  end;
end
$$;


-- RPC must be callable by service_role only.
do $perm$
declare
  v_signature regprocedure := 'public.store_admin_save_fulfillment_atomic(uuid,integer,jsonb,bigint,text,integer,integer,text,text,text,uuid,boolean)'::regprocedure;
begin
  if has_function_privilege('anon', v_signature, 'EXECUTE')
     or has_function_privilege('authenticated', v_signature, 'EXECUTE') then
    raise exception 'RPC must not be executable by anon or authenticated';
  end if;
  if not has_function_privilege('service_role', v_signature, 'EXECUTE') then
    raise exception 'service_role must be able to execute RPC';
  end if;
end
$perm$;

-- Even if called directly in a test session, non-service JWT roles are rejected.
select set_config('request.jwt.claim.role', 'authenticated', false);
do $rolecheck$
begin
  begin
    perform public.store_admin_save_fulfillment_atomic(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 0,
      '{"duration_days":30}'::jsonb,
      null, 'Item A', 1, 30, 'manual', 'DENIED', null,
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false
    );
    raise exception 'Expected non-service role to be rejected';
  exception when insufficient_privilege then
    null;
  end;
end
$rolecheck$;

commit;
