-- Preserve the existing private payment-proofs bucket rules and add PDF support.
-- This is additive: existing MIME types, files, and order records are untouched.
update storage.buckets
set allowed_mime_types = (
  select array_agg(distinct mime order by mime)
  from unnest(allowed_mime_types || array['application/pdf']::text[]) as mime
)
where id = 'payment-proofs'
  and allowed_mime_types is not null
  and not ('application/pdf' = any(allowed_mime_types));
