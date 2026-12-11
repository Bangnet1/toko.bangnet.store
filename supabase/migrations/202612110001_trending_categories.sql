-- Real-time storefront category best sellers, aggregated from paid orders.
create or replace function public.store_get_trending_categories()
returns table(category text, sold_units bigint, product_count bigint)
language sql
stable
security definer
set search_path=public
as $$
  select
    p.category::text as category,
    coalesce(sum((item.value->>'quantity')::bigint), 0)::bigint as sold_units,
    count(distinct p.id)::bigint as product_count
  from public.products p
  left join public.store_orders o
    on o.status = 'paid'
  left join lateral jsonb_array_elements(coalesce(o.items, '[]'::jsonb)) as item(value)
    on (item.value->>'product_id')::bigint = p.id::bigint
  where coalesce(p.archived, false) = false
    and nullif(trim(p.category::text), '') is not null
  group by p.category
  order by sold_units desc, product_count desc, p.category asc;
$$;

revoke all on function public.store_get_trending_categories() from public;
grant execute on function public.store_get_trending_categories() to anon, authenticated;
