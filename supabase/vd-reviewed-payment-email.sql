CREATE OR REPLACE FUNCTION vd_private.vd_queue_reviewed_email(p_reservation text, p_template text, p_subject text, p_body text, p_request_id text, p_recipient text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb; t jsonb; k text;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
 if p_request_id is null or p_request_id !~ '^[A-Za-z0-9-]{8,100}$' then raise exception 'Invalid request ID'; end if;
 if p_subject is null or length(btrim(p_subject))=0 or length(p_subject)>250 or (position(chr(10) in p_subject)>0 or position(chr(13) in p_subject)>0) or p_body is null or length(btrim(p_body))=0 or length(p_body)>30000 then raise exception 'Invalid email text'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation;
 select body into t from public.vd_admin_records where kind='template' and record_id=p_template;
 if r->>'archived'='true' then raise exception 'Archived reservations cannot receive email'; end if;
 if r is null or t is null or t->>'group' in ('Authentication','Marketing') then raise exception 'Reservation or template unavailable'; end if;
 if coalesce(r->>'email','')='' or r->>'email' is distinct from p_recipient then raise exception 'Recipient changed; review again'; end if;
 if r->>'status' in ('Cancelled','Declined','Expired') and p_template not in ('cancelled','declined','expired') then raise exception 'Reservation closed'; end if;
 if p_template in ('confirmation','welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and r->>'status' not in ('Confirmed','Checked in','Completed') then raise exception 'Confirmed booking required'; end if;
 if p_template in ('payment','payment-reminder') then
   if not exists (
     select 1 from public.vd_square_orders o
     where o.status='pending_payment' and o.environment='production' and o.payment_url is not null
       and position(o.payment_url in p_body)>0
       and (o.admin_reservation_id=p_reservation or exists(select 1 from public.vd_checkout_requests q where q.payment_order_id=o.id and q.id::text=p_reservation))
   ) then raise exception 'Generate or refresh a secure payment link for this reservation before sending'; end if;
 end if;
 k:=p_reservation||':'||p_template||':reviewed:'||auth.uid()::text||':'||p_request_id;
 perform pg_advisory_xact_lock(hashtext(p_reservation),hashtext(p_template));
 if exists(select 1 from public.vd_email_jobs where dedupe_key=k) then return; end if;
 if exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id=p_template and created_at>now()-interval '1 minute' and status<>'cancelled') then raise exception 'A matching email was recently queued'; end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(p_reservation,p_template,r->>'email',p_subject,p_body,now(),k) on conflict(dedupe_key) do nothing;
end $function$
;
