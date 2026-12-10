-- Storefront order tables and server-side checkout RPC.
-- Applied to Supabase project wectusglyacjqtapyvpr.
create table if not exists public.store_orders (
 id uuid primary key default gen_random_uuid(), order_code text not null unique,
 customer_name text not null, customer_phone text not null,
 items jsonb not null check (jsonb_typeof(items)='array' and jsonb_array_length(items)>0),
 subtotal bigint not null check (subtotal>=0), total_amount bigint not null check (total_amount>=0),
 status text not null default 'pending' check (status in ('pending','paid','failed','expired','cancelled','refunded')),
 payment_provider text not null default 'midtrans', midtrans_order_id text unique, midtrans_token text, payment_url text,
 payment_type text, payment_status text, payment_status_code text, paid_at timestamptz,
 stock_released boolean not null default false, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists store_orders_created_at_idx on public.store_orders(created_at desc);
create index if not exists store_orders_status_idx on public.store_orders(status);
alter table public.store_orders enable row level security;
create policy "Store admins can read orders" on public.store_orders for select to authenticated using (lower(coalesce(auth.jwt()->>'email',''))='bangunwicaksono553@gmail.com');
create policy "Store admins can update orders" on public.store_orders for update to authenticated using (lower(coalesce(auth.jwt()->>'email',''))='bangunwicaksono553@gmail.com') with check (lower(coalesce(auth.jwt()->>'email',''))='bangunwicaksono553@gmail.com');
-- store_create_order and store_release_order_stock are installed by the Supabase migration.
