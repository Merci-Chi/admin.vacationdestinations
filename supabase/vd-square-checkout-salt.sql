begin;

-- Private, stable HMAC key generated inside Postgres; never returned to guests.
create table if not exists vd_private.square_checkout_secrets (
  purpose text primary key check (purpose = 'checkout_hmac'),
  secret text not null check (length(secret) = 64)
);
alter table vd_private.square_checkout_secrets enable row level security;
revoke all on table vd_private.square_checkout_secrets from public, anon, authenticated;
grant select on table vd_private.square_checkout_secrets to service_role;

insert into vd_private.square_checkout_secrets (purpose, secret)
values ('checkout_hmac', replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''))
on conflict (purpose) do nothing;

create or replace function public.vd_get_square_checkout_salt()
returns text
language sql
stable
security invoker
set search_path = ''
as $$
  select secret from vd_private.square_checkout_secrets
  where purpose = 'checkout_hmac';
$$;
revoke all on function public.vd_get_square_checkout_salt() from public, anon, authenticated;
grant execute on function public.vd_get_square_checkout_salt() to service_role;

commit;