-- Sync genuine checkout intake into the admin, without recording unverified terms or payments.
begin;
create or replace function vd_private.import_checkout_request()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  p record;
  booking_id text := new.id::text;
begin
  select package_slug, package_name, amount_cents into p
  from public.vd_payment_catalog
  where package_slug=new.package_slug and active=true;

  -- Unknown/inactive packages remain in the original checkout table for review.
  if not found then return new; end if;

  insert into public.vd_admin_records(kind,record_id,body)
  values ('reservation', booking_id, jsonb_build_object(
    'id',booking_id,
    'reference','VD-'||upper(left(booking_id,8)),
    'name',trim(concat_ws(' ',new.first_name,new.last_name)),
    'email',new.email,'phone',coalesce(new.phone,''),
    'packageId',p.package_slug,'destination',p.package_name,
    'price',p.amount_cents::numeric/100,'fees',0,'paid',0,
    'status','New request','eligible','Not reviewed',
    'guests',coalesce(new.adults,0)+coalesce(new.children,0),
    'requested',coalesce(new.check_in::text,''),
    'checkin','','checkout','','resortConfirmation','','instructions','',
    'termsAccepted',false,'termsVersion',null,
    'notes',coalesce(new.notes,''),
    'createdAt',new.created_at,'agent','',
    'checkoutRequestId',booking_id,'paymentOrderId',new.payment_order_id,
    'history',jsonb_build_array(jsonb_build_object(
      'action','Website request received','at',new.created_at
    ))
  ))
  on conflict(kind,record_id) do nothing;
  return new;
end;
$$;
revoke all on function vd_private.import_checkout_request() from public,anon,authenticated;
drop trigger if exists vd_sync_admin_request on public.vd_checkout_requests;
create trigger vd_sync_admin_request after insert on public.vd_checkout_requests
for each row execute function vd_private.import_checkout_request();
commit;
