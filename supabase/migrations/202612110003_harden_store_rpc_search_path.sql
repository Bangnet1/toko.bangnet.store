-- Harden name resolution for SECURITY DEFINER RPCs without changing their
-- authorization model or public storefront behavior.
--
-- The manager atomic RPCs intentionally remain SECURITY DEFINER because they
-- coordinate writes across RLS-protected tables in one transaction. Their
-- bodies explicitly require auth.uid() and scope every sale/customer/product
-- lookup and mutation to that user. Keep pg_temp last to prevent temporary
-- objects from shadowing application objects.
alter function public.manager_create_sale_atomic(jsonb, jsonb, jsonb)
  set search_path = pg_catalog, public, pg_temp;

alter function public.manager_delete_sale_atomic(uuid)
  set search_path = pg_catalog, public, pg_temp;

alter function public.manager_update_sale_atomic(uuid, jsonb, jsonb)
  set search_path = pg_catalog, public, pg_temp;

alter function public.manager_update_sale_atomic(uuid, jsonb, jsonb, date)
  set search_path = pg_catalog, public, pg_temp;

-- Storefront trending RPCs intentionally expose aggregate sales data only.
-- Preserve anon/authenticated execution while making object resolution explicit.
alter function public.store_get_trending_categories()
  set search_path = pg_catalog, public;

alter function public.store_get_trending_products()
  set search_path = pg_catalog, public;

-- register_site_visit already uses an empty search_path; get_product_sales_stats
-- is hardened separately in 202612110002_secure_product_sales_stats_rpc.sql.
