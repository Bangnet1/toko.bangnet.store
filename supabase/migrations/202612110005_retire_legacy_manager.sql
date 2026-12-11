-- Retire legacy manager.bangnet.store database objects.
-- Preserve sales_orders and its admin RPCs: the live database still exposes
-- admin_create_manual_order/admin_delete_manual_order_restore_stock against
-- that table. Do not remove storefront or admin order functionality here.
-- No CASCADE is used; unexpected dependencies stop this migration safely.

begin;

-- Stop product catalog synchronization into the retired Manager schema.
drop trigger if exists products_sync_manager_digital_catalog on public.products;
-- Stop the old compatibility trigger that copied sales_orders into Manager.
drop trigger if exists sales_orders_create_manager_products on public.sales_orders;

-- Remove only functions dedicated to the old Manager application.
drop function if exists public.sync_manager_digital_catalog_from_product();
drop function if exists public.create_manager_products_from_store_order();
drop function if exists public.manager_create_sale_atomic(jsonb, jsonb, jsonb);
drop function if exists public.manager_delete_sale_atomic(uuid);
drop function if exists public.manager_update_sale_atomic(uuid, jsonb, jsonb);
drop function if exists public.manager_update_sale_atomic(uuid, jsonb, jsonb, date);

-- Preserve get_product_sales_stats() and sales_orders for the existing
-- admin manual-order RPC compatibility path; review them separately later.

-- Remove the 24 legacy Manager tables and their stored data.
drop table if exists
  public.manager_app_settings,
  public.manager_campaign_recipients,
  public.manager_campaigns,
  public.manager_cash_accounts,
  public.manager_cashbook_entries,
  public.manager_customer_tag_links,
  public.manager_customer_tags,
  public.manager_customers,
  public.manager_expenses,
  public.manager_journal_entries,
  public.manager_journal_lines,
  public.manager_message_logs,
  public.manager_message_reports,
  public.manager_message_templates,
  public.manager_payments,
  public.manager_product_sales_events,
  public.manager_product_templates,
  public.manager_products,
  public.manager_profiles,
  public.manager_reminder_history,
  public.manager_sale_items,
  public.manager_sales,
  public.manager_scheduled_contents,
  public.manager_subscriptions;

-- This helper was used only by triggers on legacy Manager tables.
drop function if exists public.manager_set_updated_at();

commit;
