-- Payment proof uploads are handled by the store-upload-payment-proof
-- Edge Function, which validates the order code and customer phone before
-- writing with the service role. The legacy anonymous Storage policy allows
-- arbitrary uploads under orders/ and is not used by the current storefront.
DROP POLICY IF EXISTS "Public can upload payment proofs" ON storage.objects;
