create or replace function vd_private.push_new_record()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='vd_call_slots' then
  if new.status='booked' and old.status='open' then perform vd_private.push_event('New appointment','A guest booked an appointment. Open Appointments to review their contact preference.','appointments'); end if;
 elsif tg_table_name='vd_inquiries' then
  if new.source='Website' and new.is_callback then perform vd_private.push_event('New website inquiry','A guest is waiting for your follow-up.','inquiries'); end if;
 elsif new.kind='reservation' then
  if tg_op='INSERT' then perform vd_private.push_event('New reservation','A reservation is ready for review.','reservations');
  elsif coalesce((new.body->>'paid')::numeric,0)>coalesce((old.body->>'paid')::numeric,0) then perform vd_private.push_event('Payment received','Open Reservations to review the payment.','reservations'); end if;
 end if;
 return new;
end $$;