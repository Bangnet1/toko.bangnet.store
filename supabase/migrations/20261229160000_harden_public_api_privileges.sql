-- Tighten privileges on the public Data API without changing storefront behavior.
-- RLS policies remain the row-level authorization layer; these revokes remove
-- table-level capabilities that the browser clients do not need.

begin;

-- Anonymous visitors only need SELECT/INSERT operations explicitly covered
-- by existing RLS policies. In particular, TRUNCATE is not governed by RLS.
revoke update, delete, truncate, references, trigger
on all tables in schema public
from anon;

-- Signed-in browser clients do not need schema-management capabilities.
-- Preserve CRUD grants because existing admin and customer RLS policies
-- intentionally govern those operations.
revoke truncate, references, trigger
on all tables in schema public
from authenticated;

-- Public storefront read-only/catalog RPCs: pin name resolution to trusted
-- system objects and explicitly schema-qualified public objects.
alter function public.store_get_catalog_discounts(jsonb) set search_path = '';
alter function public.store_get_trending_categories() set search_path = '';
alter function public.store_get_trending_products() set search_path = '';
alter function public.store_list_available_vouchers(bigint, jsonb) set search_path = '';
alter function public.store_preview_voucher(text, bigint) set search_path = '';
alter function public.store_preview_voucher(text, bigint, jsonb) set search_path = '';

-- Remove implicit execution for every database role, then retain the exact
-- browser roles used by the storefront. This does not change RPC logic or
-- customer-facing anonymous access.
revoke all on function public.store_get_catalog_discounts(jsonb) from public;
revoke all on function public.store_get_trending_categories() from public;
revoke all on function public.store_get_trending_products() from public;
revoke all on function public.store_list_available_vouchers(bigint, jsonb) from public;
revoke all on function public.store_preview_voucher(text, bigint) from public;
revoke all on function public.store_preview_voucher(text, bigint, jsonb) from public;

grant execute on function public.store_get_catalog_discounts(jsonb) to anon, authenticated;
grant execute on function public.store_get_trending_categories() to anon, authenticated;
grant execute on function public.store_get_trending_products() to anon, authenticated;
grant execute on function public.store_list_available_vouchers(bigint, jsonb) to anon, authenticated;
grant execute on function public.store_preview_voucher(text, bigint) to anon, authenticated;
grant execute on function public.store_preview_voucher(text, bigint, jsonb) to anon, authenticated;

commit;
