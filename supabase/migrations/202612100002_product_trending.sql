-- Public best-seller ranking based only on paid orders.
create or replace function public.store_get_trending_products()
returns table(product_id bigint, sold_units bigint)
language sql
stable
security definer
set search_path=public
as $$
 select (item->>'product_id')::bigint as product_id,
        sum((item->>'quantity')::bigint) as sold_units
 from public.store_orders o
 cross join lateral jsonb_array_elements(o.items) item
 where o.status='paid'
 group by (item->>'product_id')::bigint
 order by sold_units desc
 limit 12;
$$;
revoke all on function public.store_get_trending_products() from public;
grant execute on function public.store_get_trending_products() to anon, authenticated;
