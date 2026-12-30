-- Secure server-side phone-to-email lookup for legacy customer accounts.
-- The alias table is not readable by browser roles; only the Edge Function service role can query it.
begin;

create table if not exists public.store_customer_login_aliases (
  user_id uuid primary key references auth.users(id) on delete cascade,
  phone_e164 text not null unique,
  email text not null,
  updated_at timestamptz not null default now()
);

alter table public.store_customer_login_aliases enable row level security;
revoke all on table public.store_customer_login_aliases from public, anon, authenticated;
grant all on table public.store_customer_login_aliases to service_role;

create or replace function public.store_normalize_phone_e164(p_phone text)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v text;
begin
  v := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  if v = '' then return null; end if;
  if left(v, 1) = '0' then
    v := '62' || substr(v, 2);
  elsif left(v, 2) <> '62' then
    v := '62' || v;
  end if;
  if length(v) < 10 or length(v) > 15 then return null; end if;
  return '+' || v;
end;
$$;

create or replace function public.store_sync_customer_login_alias()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_phone text;
begin
  v_phone := public.store_normalize_phone_e164(new.raw_user_meta_data->>'phone');
  if v_phone is null or coalesce(new.email, '') = '' then
    delete from public.store_customer_login_aliases where user_id = new.id;
    return new;
  end if;

  begin
    insert into public.store_customer_login_aliases(user_id, phone_e164, email, updated_at)
    values (new.id, v_phone, lower(new.email), now())
    on conflict (user_id) do update
      set phone_e164 = excluded.phone_e164,
          email = excluded.email,
          updated_at = now();
  exception when unique_violation then
    -- A phone number already assigned to another account is not reassigned.
    update public.store_customer_login_aliases
       set email = lower(new.email), updated_at = now()
     where user_id = new.id;
  end;
  return new;
end;
$$;

drop trigger if exists store_sync_customer_login_alias on auth.users;
create trigger store_sync_customer_login_alias
after insert or update of email, raw_user_meta_data on auth.users
for each row execute function public.store_sync_customer_login_alias();

-- Backfill existing customer accounts that stored the phone in user metadata.
with candidates as (
  select
    u.id,
    public.store_normalize_phone_e164(u.raw_user_meta_data->>'phone') as phone_e164,
    lower(u.email) as email,
    row_number() over (
      partition by public.store_normalize_phone_e164(u.raw_user_meta_data->>'phone')
      order by u.created_at, u.id
    ) as rn
  from auth.users u
  where coalesce(u.email, '') <> ''
    and public.store_normalize_phone_e164(u.raw_user_meta_data->>'phone') is not null
)
insert into public.store_customer_login_aliases(user_id, phone_e164, email)
select id, phone_e164, email from candidates where rn = 1
on conflict (user_id) do update
set phone_e164 = excluded.phone_e164, email = excluded.email, updated_at = now();

revoke all on function public.store_normalize_phone_e164(text) from public, anon, authenticated;
revoke all on function public.store_sync_customer_login_alias() from public, anon, authenticated;

commit;
