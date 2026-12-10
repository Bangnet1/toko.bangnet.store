-- Bangnet Store Midtrans order schema. Applied to wectusglyacjqtapyvpr.
create table if not exists public.store_orders (
 id uuid primary key default gen_random_uuid(),
 order_code text not null unique,
 customer_name text not null,
 customer_phone text not null,
 items jsonb not null check (jsonb_typeof(items)='array' and jsonb_array_length(items)>0),
 subtotal bigint not null check (subtotal>=0),
 total_amount bigint not null check (total_amount>=0),
 status text not null default 'pending' check (status in ('pending','paid','failed','expired','cancelled','refunded')),
 payment_provider text not null default 'midtrans',
 midtrans_order_id text unique,
 midtrans_token text,
 payment_url text,
 payment_type text,
 payment_status text,
 payment_status_code text,
 paid_at timestamptz,
 stock_released boolean not null default false,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists store_orders_created_at_idx on public.store_orders(created_at desc);
create index if not exists store_orders_status_idx on public.store_orders(status);
alter table public.store_orders enable row level security;
drop policy if exists "Store admins can read orders" on public.store_orders;
create policy "Store admins can read orders" on public.store_orders for select to authenticated
 using (lower(coalesce(auth.jwt()->>'email',''))='bangunwicaksono553@gmail.com');
drop policy if exists "Store admins can update orders" on public.store_orders;
create policy "Store admins can update orders" on public.store_orders for update to authenticated
 using (lower(coalesce(auth.jwt()->>'email',''))='bangunwicaksono553@gmail.com')
 with check (lower(coalesce(auth.jwt()->>'email',''))='bangunwicaksono553@gmail.com');

create or replace function public.store_create_order(p_customer_name text,p_customer_phone text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
 v_item jsonb; v_product public.products%rowtype; v_qty integer;
 v_total bigint:=0; v_snapshot jsonb:='[]'::jsonb;
 v_order_id uuid:=gen_random_uuid();
 v_order_code text:='BN-'||upper(substr(replace(v_order_id::text,'-',''),1,10));
begin
 if length(trim(coalesce(p_customer_name,'')))<2 or length(trim(coalesce(p_customer_phone,'')))<8 then
  raise exception 'Nama dan nomor WhatsApp wajib diisi dengan benar';
 end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>20 then
  raise exception 'Item pesanan tidak valid';
 end if;
 for v_item in select value from jsonb_array_elements(p_items) order by (value->>'product_id')::bigint loop
  v_qty:=greatest(1,least(10,coalesce((v_item->>'quantity')::integer,0)));
  select * into v_product from public.products where id=(v_item->>'product_id')::bigint for update;
  if not found or v_product.archived or v_product.stock<v_qty then raise exception 'Produk tidak tersedia atau stok tidak mencukupi'; end if;
  update public.products set stock=stock-v_qty,updated_at=now() where id=v_product.id;
  v_total:=v_total+(v_product.price*v_qty);
  v_snapshot:=v_snapshot||jsonb_build_array(jsonb_build_object(
   'product_id',v_product.id,'name',v_product.name,'category',v_product.category,
   'unit_price',v_product.price,'quantity',v_qty,'duration_days',v_product.duration_days,
   'line_total',v_product.price*v_qty));
 end loop;
 insert into public.store_orders(id,order_code,customer_name,customer_phone,items,subtotal,total_amount,status,midtrans_order_id)
 values(v_order_id,v_order_code,trim(p_customer_name),regexp_replace(p_customer_phone,'[^0-9+]','','g'),
 v_snapshot,v_total,v_total,'pending',v_order_code);
 return jsonb_build_object('id',v_order_id,'order_code',v_order_code,'total_amount',v_total,'items',v_snapshot);
end; $$;

create or replace function public.store_release_order_stock(p_order_id uuid)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_order public.store_orders%rowtype; v_item jsonb;
begin
 select * into v_order from public.store_orders where id=p_order_id for update;
 if not found or v_order.stock_released or v_order.status='paid' then return false; end if;
 for v_item in select value from jsonb_array_elements(v_order.items) loop
  update public.products set stock=stock+(v_item->>'quantity')::integer,updated_at=now()
  where id=(v_item->>'product_id')::bigint;
 end loop;
 update public.store_orders set stock_released=true,updated_at=now() where id=p_order_id;
 return true;
end; $$;
revoke all on function public.store_create_order(text,text,jsonb) from public,anon,authenticated;
revoke all on function public.store_release_order_stock(uuid) from public,anon,authenticated;
grant execute on function public.store_create_order(text,text,jsonb) to service_role;
grant execute on function public.store_release_order_stock(uuid) to service_role;
