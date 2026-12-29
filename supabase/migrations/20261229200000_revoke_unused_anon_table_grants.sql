-- Remove anonymous table privileges that have no matching anon RLS policy.
-- Public read access is preserved where an anon SELECT policy exists.
-- Order/payment tables are intentionally excluded from this migration.
REVOKE ALL PRIVILEGES ON TABLE
  public.admin_push_subscriptions,
  public.broadcast_prospects
FROM anon;

REVOKE INSERT ON TABLE
  public.product_categories,
  public.products,
  public.store_settings,
  public.store_vouchers,
  public.store_product_reviews
FROM anon;
