-- Minimize data sent from the store_orders trigger to the admin web-push function.
-- The Edge Function only consumes type, table, title, and body.
-- Keep the existing Vault lookup, trigger conditions, timeout, and pg_net call unchanged.
CREATE OR REPLACE FUNCTION public.admin_push_notify_order_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  target_url text;
  webhook_secret text;
  event_title text;
  event_body text;
begin
  select decrypted_secret into target_url
  from vault.decrypted_secrets
  where name = 'admin_push_function_url'
  limit 1;

  select decrypted_secret into webhook_secret
  from vault.decrypted_secrets
  where name = 'admin_push_webhook_secret'
  limit 1;

  if target_url is null or webhook_secret is null then
    return new;
  end if;

  if tg_op = 'INSERT' then
    event_title := 'Pesanan baru masuk';
    event_body := coalesce(new.order_code, 'Pesanan baru') || ' · ' || coalesce(new.customer_name, 'Pelanggan');
  elsif new.payment_proof_path is distinct from old.payment_proof_path and new.payment_proof_path is not null then
    event_title := 'Bukti pembayaran masuk';
    event_body := coalesce(new.order_code, 'Pesanan') || ' · Menunggu verifikasi admin';
  else
    return new;
  end if;

  perform net.http_post(
    url := target_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-admin-push-secret', webhook_secret
    ),
    body := jsonb_build_object(
      'type', tg_op,
      'table', tg_table_name,
      'schema', tg_table_schema,
      'title', event_title,
      'body', event_body
    ),
    timeout_milliseconds := 5000
  );
  return new;
end;
$function$;
