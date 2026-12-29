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
  status text not null,
  items jsonb not null,
  fulfillment_status text,
  updated_at timestamptz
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

insert into public.store_orders (id, status, items, fulfillment_status)
values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'paid',
  '[{"name":"Item A","quantity":1},{"name":"Item B","quantity":1}]'::jsonb,
  null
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
