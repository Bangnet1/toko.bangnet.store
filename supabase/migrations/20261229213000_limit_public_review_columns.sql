-- Restrict anonymous reads to fields rendered in public product reviews.
-- Internal order/user identifiers remain available to authenticated admin workflows.
REVOKE SELECT ON TABLE public.store_product_reviews FROM anon;
GRANT SELECT (
  id,
  product_id,
  product_name,
  rating,
  review_text,
  created_at,
  photo_urls,
  customer_name
) ON TABLE public.store_product_reviews TO anon;

-- Vouchers are exposed to storefront visitors through vetted RPC functions.
-- No anonymous SELECT RLS policy exists for direct table access.
REVOKE SELECT ON TABLE public.store_vouchers FROM anon;
