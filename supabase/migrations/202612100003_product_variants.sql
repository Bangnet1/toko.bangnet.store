-- Product variants: each option owns its duration, sale price, cost and stock.
alter table public.products
 add column if not exists variants jsonb not null default '[]'::jsonb;
alter table public.products
 add constraint products_variants_is_array check (jsonb_typeof(variants)='array');

-- Preserve legacy single-variant labels by migrating them into a one-option list.
update public.products
set variants=jsonb_build_array(jsonb_build_object(
 'id',gen_random_uuid()::text,
 'name',variant,
 'duration_days',coalesce(duration_days,0),
 'price',price,
 'cost',coalesce(cost,0),
 'stock',stock
))
where coalesce(trim(variant),'')<>'' and jsonb_array_length(variants)=0;

-- Orders snapshot the selected variant so historical orders never change when catalog pricing changes.
create or replace function public.store_create_order(p_customer_name text,p_customer_phone text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
 v_item jsonb; v_product public.products%rowtype; v_qty integer;
 v_total bigint:=0; v_snapshot jsonb:='[]'::jsonb;
 v_order_id uuid:=gen_random_uuid();
 v_order_code text:='BN-'||upper(substr(replace(v_order_id::text,'-',''),1,10));
 v_variant jsonb; v_variant_id text; v_price bigint; v_duration integer; v_variant_name text;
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
  if not found or v_product.archived then raise exception 'Produk tidak tersedia'; end if;
  v_variant_id:=nullif(v_item->>'variant_id','');
  v_variant:=null;
  if jsonb_array_length(coalesce(v_product.variants,'[]'::jsonb))>0 then
   if v_variant_id is null then raise exception 'Silakan pilih varian produk'; end if;
   select value into v_variant from jsonb_array_elements(v_product.variants) where value->>'id'=v_variant_id;
   if v_variant is null then raise exception 'Varian produk tidak tersedia'; end if;
   if coalesce((v_variant->>'stock')::integer,0)<v_qty then raise exception 'Stok varian tidak mencukupi'; end if;
   v_price:=coalesce((v_variant->>'price')::bigint,0);
   v_duration:=coalesce((v_variant->>'duration_days')::integer,0);
   v_variant_name:=v_variant->>'name';
   update public.products p set
    variants=(select jsonb_agg(case when x.value->>'id'=v_variant_id then jsonb_set(x.value,'{stock}',to_jsonb(greatest(0,coalesce((x.value->>'stock')::integer,0)-v_qty)),true) else x.value end order by x.ordinality) from jsonb_array_elements(p.variants) with ordinality x(value,ordinality)),
    stock=(select coalesce(sum((z.value->>'stock')::integer),0) from jsonb_array_elements(p.variants) z(value)) - v_qty,
    updated_at=now()
   where p.id=v_product.id;
   -- The aggregate stock is recomputed from the updated variant array.
   update public.products p set stock=(select coalesce(sum((z.value->>'stock')::integer),0) from jsonb_array_elements(p.variants) z(value)) where p.id=v_product.id;
  else
   if v_product.stock<v_qty then raise exception 'Stok produk tidak mencukupi'; end if;
   v_price:=v_product.price; v_duration:=coalesce(v_product.duration_days,0); v_variant_name:=null;
   update public.products set stock=stock-v_qty,updated_at=now() where id=v_product.id;
  end if;
  if v_price<=0 then raise exception 'Harga produk tidak valid'; end if;
  v_total:=v_total+(v_price*v_qty);
  v_snapshot:=v_snapshot||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
   'product_id',v_product.id,'variant_id',v_variant_id,'variant_name',v_variant_name,
   'name',v_product.name,'category',v_product.category,'unit_price',v_price,
   'quantity',v_qty,'duration_days',v_duration,'line_total',v_price*v_qty)));
 end loop;
 insert into public.store_orders(id,order_code,customer_name,customer_phone,items,subtotal,total_amount,status,midtrans_order_id)
 values(v_order_id,v_order_code,trim(p_customer_name),regexp_replace(p_customer_phone,'[^0-9+]','','g'),
 v_snapshot,v_total,v_total,'pending',v_order_code);
 return jsonb_build_object('id',v_order_id,'order_code',v_order_code,'total_amount',v_total,'items',v_snapshot);
end; $$;

create or replace function public.store_release_order_stock(p_order_id uuid)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_order public.store_orders%rowtype; v_item jsonb; v_variant_id text;
begin
 select * into v_order from public.store_orders where id=p_order_id for update;
 if not found or v_order.stock_released or v_order.status='paid' then return false; end if;
 for v_item in select value from jsonb_array_elements(v_order.items) loop
  v_variant_id:=nullif(v_item->>'variant_id','');
  if v_variant_id is not null then
   update public.products p set
    variants=(select jsonb_agg(case when x.value->>'id'=v_variant_id then jsonb_set(x.value,'{stock}',to_jsonb(coalesce((x.value->>'stock')::integer,0)+(v_item->>'quantity')::integer),true) else x.value end order by x.ordinality) from jsonb_array_elements(p.variants) with ordinality x(value,ordinality)),
    updated_at=now()
   where p.id=(v_item->>'product_id')::bigint;
   update public.products p set stock=(select coalesce(sum((z.value->>'stock')::integer),0) from jsonb_array_elements(p.variants) z(value)) where p.id=(v_item->>'product_id')::bigint;
  else
   update public.products set stock=stock+(v_item->>'quantity')::integer,updated_at=now()
   where id=(v_item->>'product_id')::bigint;
  end if;
 end loop;
 update public.store_orders set stock_released=true,updated_at=now() where id=p_order_id;
 return true;
end; $$;
revoke all on function public.store_create_order(text,text,jsonb) from public,anon,authenticated;
revoke all on function public.store_release_order_stock(uuid) from public,anon,authenticated;
grant execute on function public.store_create_order(text,text,jsonb) to service_role;
grant execute on function public.store_release_order_stock(uuid) to service_role;
