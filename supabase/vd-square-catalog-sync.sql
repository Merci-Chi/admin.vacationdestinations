begin;
-- Published packages are the source of truth for online checkout prices.
create or replace function vd_private.sync_square_catalog()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    update public.vd_payment_catalog set active = false
    where package_slug = old.id;
    return old;
  end if;

  if tg_op = 'UPDATE' and old.id <> new.id then
    update public.vd_payment_catalog set active = false
    where package_slug = old.id;
  end if;

  if new.fees = 0 and new.price > 0
     and new.price = round(new.price, 2)
     and new.price <= 21474836.47 then
    insert into public.vd_payment_catalog
      (package_slug, package_name, package_image, amount_cents, active)
    values
      (new.id, new.title, coalesce(new.image, ''), (new.price * 100)::integer, true)
    on conflict (package_slug) do update set
      package_name = excluded.package_name,
      package_image = excluded.package_image,
      amount_cents = excluded.amount_cents,
      active = true;
  else
    update public.vd_payment_catalog set active = false
    where package_slug = new.id;
  end if;
  return new;
end;
$$;

revoke all on function vd_private.sync_square_catalog()
from public, anon, authenticated;

create or replace trigger vd_sync_square_catalog
after insert or update of id, title, price, fees, image or delete
on public.vd_public_packages
for each row execute function vd_private.sync_square_catalog();

-- Reconcile existing published prices without changing past orders.
insert into public.vd_payment_catalog
  (package_slug, package_name, package_image, amount_cents, active)
select id, title, coalesce(image, ''), (price * 100)::integer, true
from public.vd_public_packages
where fees = 0 and price > 0
  and price = round(price, 2) and price <= 21474836.47
on conflict (package_slug) do update set
  package_name = excluded.package_name,
  package_image = excluded.package_image,
  amount_cents = excluded.amount_cents,
  active = true;

update public.vd_payment_catalog c set active = false
where not exists (
  select 1 from public.vd_public_packages p
  where p.id = c.package_slug and p.fees = 0
    and p.price > 0 and p.price = round(p.price, 2)
    and p.price <= 21474836.47
);
commit;