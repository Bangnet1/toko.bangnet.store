-- Retire the legacy manager.bangnet.store database.
-- This migration intentionally removes only legacy Manager objects and the
-- obsolete sales_orders compatibility path. Storefront/admin tables remain.
-- No CASCADE is used so unexpected dependencies stop the migration safely.

begin;

-- Stop cross-application synchronization before removing Manager objects.
drop trigger if exists products_sync_manager_digital_catalog on public.products;
drop trigger if exists sales_orders_create_manager_products on public.sales_orders;

-- Remove legacy Manager and sales_orders-dependent RPCs.
drop function if exists public.sync_manager_digital_catalog_from_product();
drop function if exists public.create_manager_products_from_store_order();
drop function if exists public.manager_create_sale_atomic(jsonb, jsonb, jsonb);
drop function if exists public.manager_delete_sale_atomic(uuid);
drop function if exists public.manager_update_sale_atomic(uuid, jsonb, jsonb);
drop function if exists public.manager_update_sale_atomic(uuid, jsonb, jsonb, date);
drop function if exists public.get_product_sales_stats();

-- Remove the legacy Manager schema (all 24 tables) and old order table.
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
  public.manager_subscriptions,
  public.sales_orders;

-- This helper was used only by triggers on legacy Manager tables.
drop function if exists public.manager_set_updated_at();

commit;
