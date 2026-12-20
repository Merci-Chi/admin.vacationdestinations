begin;
-- Prevent stale dashboard writes from changing active or verified payments.
create or replace function vd_private.guard_square_payment_record()
returns trigger language plpgsql security definer set search_path='' as $$
declare linked boolean; entry jsonb;
begin
 if coalesce(auth.jwt()->>'role','')<>'authenticated' or old.kind<>'reservation' then if tg_op='DELETE' then return old; else return new; end if; end if;
 select exists(select 1 from public.vd_square_orders o join public.vd_square_checkout_attempts a on a.order_id=o.id where (o.admin_reservation_id=old.record_id or exists(select 1 from public.vd_checkout_requests q where q.payment_order_id=o.id and q.id::text=old.record_id)) and a.status in ('creating','open','paid')) into linked;
 if tg_op='DELETE' then if linked then raise exception 'A Square payment or checkout is linked to this reservation'; end if; return old; end if;
 if old.body->>'paymentOrderId' is distinct from new.body->>'paymentOrderId' then raise exception 'Payment order reference cannot be edited'; end if;
 for entry in select value from jsonb_array_elements(coalesce(old.body->'paymentHistory','[]'::jsonb)) where value->>'provider'='Square' loop
 if not coalesce(new.body->'paymentHistory','[]'::jsonb) @> jsonb_build_array(entry) or coalesce((new.body->>'paid')::numeric,0)<coalesce((old.body->>'paid')::numeric,0) then raise exception 'Verified Square payment cannot be removed or reduced'; end if; end loop;
 for entry in select value from jsonb_array_elements(coalesce(new.body->'paymentHistory','[]'::jsonb)) where value->>'provider'='Square' loop
 if not coalesce(old.body->'paymentHistory','[]'::jsonb) @> jsonb_build_array(entry) then raise exception 'Only the payment service can record verified Square payments'; end if; end loop;
 if exists(select 1 from public.vd_square_orders o join public.vd_square_checkout_attempts a on a.order_id=o.id where (o.admin_reservation_id=old.record_id or exists(select 1 from public.vd_checkout_requests q where q.payment_order_id=o.id and q.id::text=old.record_id)) and a.status in ('creating','open'))
 and ((old.body->'paid') is distinct from (new.body->'paid') or (old.body->'price') is distinct from (new.body->'price') or (old.body->'fees') is distinct from (new.body->'fees') or (new.body->>'status' in ('Cancelled','Canceled','Refunded','Declined','Closed','Expired') and old.body->>'status' is distinct from new.body->>'status')) then raise exception 'Cancel the active Square checkout before changing the reservation balance or cancelling'; end if;
 return new;
end $$;
revoke all on function vd_private.guard_square_payment_record() from public,anon,authenticated;
create or replace trigger vd_guard_square_payment_record before update or delete on public.vd_admin_records for each row execute function vd_private.guard_square_payment_record();
create or replace function public.vd_begin_square_attempt(p_order uuid,p_attempt uuid)
returns boolean language plpgsql set search_path='' as $$
declare o public.vd_square_orders%rowtype; r record; v_total numeric:=0; v_count int:=0; v_expected int;
begin
 select * into o from public.vd_square_orders where id=p_order;
 if not found or o.status='paid' then raise exception 'Order unavailable'; end if;
 select case when o.admin_reservation_id is not null then 1 else cardinality(o.package_slugs) end into v_expected;
 for r in select ar.body from public.vd_admin_records ar where ar.kind='reservation' and (ar.record_id=o.admin_reservation_id or exists(select 1 from public.vd_checkout_requests q where q.payment_order_id=o.id and q.id::text=ar.record_id)) order by ar.record_id for update of ar loop
 if r.body->>'status' in ('Cancelled','Canceled','Refunded','Declined','Closed','Expired') then raise exception 'Reservation unavailable'; end if;
 v_total:=v_total+coalesce((r.body->>'price')::numeric,0)+coalesce((r.body->>'fees')::numeric,0)-coalesce((r.body->>'paid')::numeric,0);
 v_count:=v_count+1;
 end loop;
 if v_count<>v_expected or round(v_total*100)<>o.amount_cents or v_total<=0 then raise exception 'Reservation balance changed'; end if;
 insert into public.vd_square_checkout_attempts(id,order_id) values(p_attempt,p_order);
 return true;
end $$;
revoke all on function public.vd_begin_square_attempt(uuid,uuid) from public,anon,authenticated;
grant execute on function public.vd_begin_square_attempt(uuid,uuid) to service_role;
commit;