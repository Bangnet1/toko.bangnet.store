-- The legacy sales statistics RPC reads sales_orders, whose RLS policy is admin-only.
-- Run it as the caller so that the table's existing RLS policy is enforced.
create or replace function public.get_product_sales_stats()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $function$
  with item_rows as (
    select
      coalesce(nullif(btrim(x.item->>'product_name'), ''), 'Produk tidak bernama') as product_name,
      greatest(coalesce((x.item->>'quantity')::integer, 0), 0) as quantity
    from public.sales_orders as orders
    cross join lateral jsonb_array_elements(orders.order_items) as x(item)
    where orders.status in ('terjual', 'dibayar', 'selesai')
  ),
  product_totals as (
    select product_name, sum(quantity)::bigint as quantity_sold
    from item_rows
    group by product_name
  )
  select jsonb_build_object(
    'total_products_sold', coalesce((select sum(quantity_sold) from product_totals), 0),
    'products', coalesce(
      (select jsonb_agg(jsonb_build_object('product_name', product_name, 'quantity_sold', quantity_sold) order by product_name)
       from product_totals),
      '[]'::jsonb
    )
  );
$function$;

revoke all on function public.get_product_sales_stats() from public, anon;
grant execute on function public.get_product_sales_stats() to authenticated;
