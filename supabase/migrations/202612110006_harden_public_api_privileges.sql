-- Stage 3: least-privilege grants for the exposed public schema.
--
-- Prepared on the security branch only. This migration has NOT been applied
-- to production. Review and apply only after the release/rollback plan is approved.
--
-- Preserve storefront/admin behavior:
--   * anon retains public SELECT policies for active products, categories,
--     settings and public reviews.
--   * anon retains INSERT on sales_orders for the legacy visitor checkout path.
--   * authenticated retains the table grants needed by the admin dashboard;
--     RLS policies remain the row-level authorization boundary.
--   * pink_pig_scores is a separate public game feature; its intended
--     anon INSERT/SELECT grants are not changed.
--   * service_role privileges are not changed.

-- TRUNCATE bypasses RLS. It is not needed by either browser role.
revoke truncate on all tables in schema public
  from anon, authenticated, public;

-- Public visitors may read the storefront catalog but must not mutate it.
revoke insert, update, delete on table
  public.products,
  public.product_categories,
  public.store_orders,
  public.store_product_reviews,
  public.store_settings
from anon;

-- Preserve only the legacy anonymous INSERT path on sales_orders.
revoke update, delete on table public.sales_orders from anon;

-- The storefront invokes these aggregate-only RPCs to display trending
-- products/categories. Keep EXECUTE for anon/authenticated, but ensure
-- object resolution is deterministic and system objects resolve first.
alter function public.store_get_trending_categories()
  set search_path = pg_catalog, public, pg_temp;

alter function public.store_get_trending_products()
  set search_path = pg_catalog, public, pg_temp;

-- Anonymous clients no longer need sequence access for products/categories
-- because their INSERT privileges have been removed. Keep the sales_orders
-- sequence for the retained legacy anonymous INSERT path.
revoke usage, select, update on sequence
  public.products_id_seq,
  public.product_categories_id_seq
from anon;

-- Fail the migration if its core least-privilege invariants are not met.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'products',
    'product_categories',
    'store_orders',
    'store_product_reviews',
    'store_settings',
    'sales_orders',
    'store_fulfillments',
    'store_order_tracking_limits',
    'pink_pig_scores'
  ]
  loop
    if has_table_privilege('anon', format('public.%I', v_table), 'TRUNCATE')
       or has_table_privilege('authenticated', format('public.%I', v_table), 'TRUNCATE') then
      raise exception 'Stage 3 invariant failed: TRUNCATE remains granted on public.%', v_table;
    end if;
  end loop;

  if has_table_privilege('anon', 'public.products', 'INSERT')
     or has_table_privilege('anon', 'public.products', 'UPDATE')
     or has_table_privilege('anon', 'public.products', 'DELETE')
     or has_table_privilege('anon', 'public.product_categories', 'INSERT')
     or has_table_privilege('anon', 'public.product_categories', 'UPDATE')
     or has_table_privilege('anon', 'public.product_categories', 'DELETE')
     or has_table_privilege('anon', 'public.store_orders', 'INSERT')
     or has_table_privilege('anon', 'public.store_orders', 'UPDATE')
     or has_table_privilege('anon', 'public.store_orders', 'DELETE')
     or has_table_privilege('anon', 'public.store_product_reviews', 'INSERT')
     or has_table_privilege('anon', 'public.store_product_reviews', 'UPDATE')
     or has_table_privilege('anon', 'public.store_product_reviews', 'DELETE')
     or has_table_privilege('anon', 'public.store_settings', 'INSERT')
     or has_table_privilege('anon', 'public.store_settings', 'UPDATE')
     or has_table_privilege('anon', 'public.store_settings', 'DELETE') then
    raise exception 'Stage 3 invariant failed: anonymous write privilege remains on a protected storefront table';
  end if;

  if not has_table_privilege('anon', 'public.sales_orders', 'INSERT') then
    raise exception 'Stage 3 invariant failed: legacy visitor checkout INSERT was removed';
  end if;

  if not has_table_privilege('anon', 'public.products', 'SELECT')
     or not has_table_privilege('anon', 'public.product_categories', 'SELECT')
     or not has_table_privilege('anon', 'public.store_settings', 'SELECT')
     or not has_table_privilege('anon', 'public.store_product_reviews', 'SELECT') then
    raise exception 'Stage 3 invariant failed: a required public storefront read grant was removed';
  end if;

  if not has_table_privilege('authenticated', 'public.products', 'INSERT')
     or not has_table_privilege('authenticated', 'public.products', 'UPDATE')
     or not has_table_privilege('authenticated', 'public.products', 'DELETE')
     or not has_table_privilege('authenticated', 'public.product_categories', 'INSERT')
     or not has_table_privilege('authenticated', 'public.product_categories', 'UPDATE')
     or not has_table_privilege('authenticated', 'public.product_categories', 'DELETE')
     or not has_table_privilege('authenticated', 'public.store_settings', 'UPDATE')
     or not has_table_privilege('authenticated', 'public.store_orders', 'UPDATE') then
    raise exception 'Stage 3 invariant failed: an authenticated admin dashboard grant is missing';
  end if;

  if not has_function_privilege('anon', 'public.store_get_trending_categories()', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.store_get_trending_categories()', 'EXECUTE')
     or not has_function_privilege('anon', 'public.store_get_trending_products()', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.store_get_trending_products()', 'EXECUTE') then
    raise exception 'Stage 3 invariant failed: storefront trending RPC execution was removed';
  end if;
end
$$;
