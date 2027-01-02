-- Anonymous clients do not need PostgreSQL maintenance privileges.
-- Preserve existing public read/write grants and RLS policies; this only
-- removes the MAINTAIN table privilege from the anon role.
REVOKE MAINTAIN ON TABLE
  public.pink_pig_scores,
  public.product_categories,
  public.products,
  public.sales_orders,
  public.store_orders,
  public.store_product_reviews,
  public.store_settings,
  public.store_vouchers
FROM anon;
