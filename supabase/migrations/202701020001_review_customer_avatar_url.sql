begin;
alter table public.store_product_reviews
  add column if not exists avatar_url text;
comment on column public.store_product_reviews.avatar_url is 'Public URL of the customer profile avatar captured when the review is submitted.';
commit;
