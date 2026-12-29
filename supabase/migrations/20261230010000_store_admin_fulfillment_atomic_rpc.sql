create or replace function public.store_admin_save_fulfillment_atomic(
  p_order_id uuid,
  p_item_index integer,
  p_item_patch jsonb,
  p_product_id bigint,
  p_product_name text,
  p_quantity integer,
  p_duration_days integer,
  p_delivery_type text,
  p_delivery_data text,
  p_notes text,
  p_created_by uuid,
  p_resend boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.store_orders%rowtype;
  v_previous public.store_fulfillments%rowtype;
  v_item_count integer;
  v_updated_items jsonb;
  v_current_item jsonb;
  v_start_at timestamptz;
  v_expires_at timestamptz;
  v_delivered_at timestamptz;
  v_is_resend boolean := false;
  v_delivered boolean := false;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception using errcode = '42501', message = 'Service role required';
  end if;

  if p_order_id is null
     or p_item_index is null or p_item_index < 0
     or p_item_patch is null or jsonb_typeof(p_item_patch) <> 'object'
     or p_quantity is null or p_quantity <= 0
     or p_duration_days is null or p_duration_days < 0
     or p_delivery_type is null or p_delivery_type not in ('voucher_code', 'serial_number', 'account', 'manual')
     or nullif(btrim(coalesce(p_product_name, '')), '') is null
     or nullif(btrim(coalesce(p_delivery_data, '')), '') is null
     or char_length(btrim(p_delivery_data)) > 10000
     or char_length(btrim(coalesce(p_notes, ''))) > 1000
     or p_created_by is null then
    raise exception using errcode = '22023', message = 'Invalid fulfillment input';
  end if;

  -- Validate the patch shape and keep duration consistent with the fulfillment row.
  if exists (
    select 1
      from jsonb_object_keys(p_item_patch) as patch_keys(key)
     where key not in ('variant_id', 'variant_name', 'duration_days')
  )
     or not (p_item_patch ? 'duration_days')
     or jsonb_typeof(p_item_patch -> 'duration_days') <> 'number'
     or (p_item_patch ->> 'duration_days') !~ '^[0-9]+$'
     or (p_item_patch ->> 'duration_days')::numeric <> p_duration_days
     or (p_item_patch ? 'variant_id' and jsonb_typeof(p_item_patch -> 'variant_id') <> 'string')
     or (p_item_patch ? 'variant_name' and jsonb_typeof(p_item_patch -> 'variant_name') <> 'string') then
    raise exception using errcode = '22023', message = 'Invalid item snapshot patch';
  end if;

  -- Serialize every fulfillment operation for the same order.
  select *
    into v_order
    from public.store_orders
   where id = p_order_id
   for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Order not found';
  end if;
  if v_order.status <> 'paid' then
    raise exception using errcode = '22023', message = 'Order is not paid';
  end if;

  v_item_count := case
    when jsonb_typeof(v_order.items) = 'array' then jsonb_array_length(v_order.items)
    else 0
  end;

  if p_item_index >= v_item_count then
    raise exception using errcode = '22023', message = 'Invalid order item index';
  end if;

  v_current_item := v_order.items -> p_item_index;
  if jsonb_typeof(v_current_item) <> 'object' then
    raise exception using errcode = '22023', message = 'Invalid order item';
  end if;

  v_updated_items := jsonb_set(
    v_order.items,
    array[p_item_index::text],
    v_current_item || p_item_patch,
    false
  );

  -- The order lock above also serializes the no-existing-row case for this item.
  select *
    into v_previous
    from public.store_fulfillments
   where order_id = p_order_id and item_index = p_item_index
   for update;

  v_is_resend := coalesce(p_resend, false) and found;
  if v_is_resend then
    v_start_at := coalesce(v_previous.start_at, clock_timestamp());
    v_expires_at := v_previous.expires_at;
    v_delivered_at := coalesce(v_previous.delivered_at, v_start_at);
  else
    v_start_at := clock_timestamp();
    v_expires_at := case
      when p_duration_days > 0 then v_start_at + make_interval(days => p_duration_days)
      else null
    end;
    v_delivered_at := v_start_at;
  end if;

  update public.store_orders
     set items = v_updated_items,
         updated_at = v_start_at
   where id = p_order_id;

  insert into public.store_fulfillments (
    order_id, item_index, product_id, product_name, quantity, duration_days,
    delivery_type, delivery_data, notes, start_at, expires_at, delivered_at,
    created_by, updated_at
  ) values (
    p_order_id, p_item_index, p_product_id, p_product_name, p_quantity, p_duration_days,
    p_delivery_type, btrim(p_delivery_data), nullif(btrim(coalesce(p_notes, '')), ''),
    v_start_at, v_expires_at, v_delivered_at, p_created_by, v_start_at
  )
  on conflict (order_id, item_index) do update set
    product_id = excluded.product_id,
    product_name = excluded.product_name,
    quantity = excluded.quantity,
    duration_days = excluded.duration_days,
    delivery_type = excluded.delivery_type,
    delivery_data = excluded.delivery_data,
    notes = excluded.notes,
    start_at = excluded.start_at,
    expires_at = excluded.expires_at,
    delivered_at = excluded.delivered_at,
    created_by = excluded.created_by,
    updated_at = excluded.updated_at;

  select v_item_count > 0
     and count(distinct item_index) = v_item_count
    into v_delivered
    from public.store_fulfillments
   where order_id = p_order_id
     and item_index >= 0
     and item_index < v_item_count;

  update public.store_orders
     set fulfillment_status = case when v_delivered then 'delivered' else 'partially_delivered' end,
         updated_at = clock_timestamp()
   where id = p_order_id;

  return jsonb_build_object(
    'success', true,
    'fulfillment_status', case when v_delivered then 'delivered' else 'partially_delivered' end,
    'duration_days', p_duration_days,
    'expires_at', v_expires_at
  );
end;
$$;

revoke all on function public.store_admin_save_fulfillment_atomic(
  uuid, integer, jsonb, bigint, text, integer, integer, text, text, text, uuid, boolean
) from public, anon, authenticated;

grant execute on function public.store_admin_save_fulfillment_atomic(
  uuid, integer, jsonb, bigint, text, integer, integer, text, text, text, uuid, boolean
) to service_role;
