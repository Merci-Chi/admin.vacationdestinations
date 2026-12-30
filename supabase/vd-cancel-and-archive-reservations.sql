-- Preserve Square safeguards and stop future jobs and payment links for archived bookings.
begin;
CREATE OR REPLACE FUNCTION vd_private.guard_square_payment_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 and ((old.body->'paid') is distinct from (new.body->'paid') or (old.body->'price') is distinct from (new.body->'price') or (old.body->'fees') is distinct from (new.body->'fees') or (new.body->>'archived'='true' and old.body->>'archived' is distinct from 'true') or (new.body->>'status' in ('Cancelled','Canceled','Refunded','Declined','Closed','Expired') and old.body->>'status' is distinct from new.body->>'status')) then raise exception 'Cancel the active Square checkout before changing the reservation balance or cancelling'; end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.validate_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare b jsonb:=new.body; oldb jsonb; existing_price numeric; existing_paid numeric;
begin
 if tg_op='UPDATE' then oldb:=old.body; end if;
 if b->>'id' is distinct from new.record_id then raise exception 'Record ID mismatch'; end if;
 new.updated_at:=now();
 if new.kind='reservation' then
  if coalesce(b->>'name','')='' or coalesce(b->>'email','') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Guest name and valid email required'; end if;
  if coalesce((b->>'price')::numeric,-1)<0 or coalesce((b->>'fees')::numeric,-1)<0 or coalesce((b->>'paid')::numeric,-1)<0 then raise exception 'Invalid payment amounts'; end if;
  if b->>'archived'='true' and coalesce(b->>'status','') not in ('Cancelled','Declined','Expired','Completed') then raise exception 'Close the reservation before archiving'; end if;
  if coalesce(b->>'status','') not in ('New request','Under review','Needs information','Awaiting dates','Awaiting resort','Awaiting payment','Confirmed','Checked in','Completed','Cancelled','Declined','Expired') then raise exception 'Invalid status'; end if;
  if current_user='authenticated' then
   if tg_op='INSERT' and (coalesce((b->>'termsAccepted')::boolean,false) or coalesce((b->>'paid')::numeric,0)>0 or b->>'status' in ('Confirmed','Checked in','Completed')) then raise exception 'Verified terms and payment must be recorded separately'; end if;
   if tg_op='UPDATE' and (b->'termsAccepted' is distinct from oldb->'termsAccepted' or b->'termsVersion' is distinct from oldb->'termsVersion') then raise exception 'Terms acceptance must be captured through the verified intake flow'; end if;
   if tg_op='UPDATE' and b->>'packageId'=oldb->>'packageId' and b->'price' is distinct from oldb->'price' then raise exception 'Existing package price is locked'; end if;
   if tg_op='UPDATE' and (b->>'paid')::numeric<(oldb->>'paid')::numeric then raise exception 'Refunds require the authorized payment integration'; end if;
   if tg_op='UPDATE' and (b->>'paid')::numeric>(oldb->>'paid')::numeric and (
      jsonb_array_length(coalesce(b->'paymentHistory','[]'::jsonb))<>jsonb_array_length(coalesce(oldb->'paymentHistory','[]'::jsonb))+1
      or coalesce(b->'paymentHistory'->-1->>'reference','')=''
      or (b->'paymentHistory'->-1->>'amount')::numeric is distinct from (b->>'paid')::numeric-(oldb->>'paid')::numeric
      or exists(select 1 from jsonb_array_elements(coalesce(oldb->'paymentHistory','[]'::jsonb)) h where h->>'reference'=b->'paymentHistory'->-1->>'reference')
   ) then raise exception 'A unique verified external payment reference is required'; end if;
   if tg_op='INSERT' or b->>'packageId' is distinct from oldb->>'packageId' then
    select (body->>'price')::numeric into existing_price from public.vd_admin_records where kind='package' and record_id=b->>'packageId' and coalesce((body->>'published')::boolean,false);
    if existing_price is null or existing_price<>(b->>'price')::numeric then raise exception 'Package or price invalid'; end if;
   end if;
  end if;
  if b->>'status' in ('Confirmed','Checked in','Completed') and (
   coalesce(b->>'eligible','')<>'Qualified' or not coalesce((b->>'termsAccepted')::boolean,false)
   or not exists(select 1 from public.vd_policy_acceptances a where a.reservation_id=new.record_id and a.policy_id='package-terms' and a.version=(b->>'termsVersion')::integer)
   or coalesce(b->>'resortConfirmation','')='' or coalesce(b->>'instructions','')=''
   or nullif(b->>'checkin','') is null or nullif(b->>'checkout','') is null
   or (b->>'checkout')::date <= (b->>'checkin')::date
   or (b->>'paid')::numeric < (b->>'price')::numeric + (b->>'fees')::numeric
  ) then raise exception 'Booking requirements are incomplete'; end if;
 elsif new.kind='policy' then
  if coalesce((b->>'published')::boolean,false) then
   if coalesce(b->>'content','')='' or coalesce((b->>'version')::integer,0)<1 then raise exception 'Published policy requires content and version'; end if;
   if tg_op='UPDATE' and (b->'content' is distinct from oldb->'content' or b->'version' is distinct from oldb->'version') and (b->>'version')::integer<>coalesce((oldb->>'version')::integer,0)+1 then raise exception 'Publish a new sequential policy version'; end if;
  end if;
 elsif new.kind='package' then
  if coalesce(b->>'title','')='' or coalesce((b->>'price')::numeric,-1)<0 or coalesce((b->>'fees')::numeric,-1)<0 then raise exception 'Package details invalid'; end if;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.schedule_reservation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb:=new.body; oldr jsonb; rule record; due timestamptz; tz text; dest_date date; schedule_key text;
begin
 if new.kind<>'reservation' then return new; end if;
 if tg_op='UPDATE' then oldr:=old.body; end if;
 if r->>'archived'='true' then
  update public.vd_email_jobs set status='cancelled' where reservation_id=new.record_id and status='queued';
  return new;
 end if;
 if r->>'status' in ('Cancelled','Declined','Expired') then
  update public.vd_email_jobs set status='cancelled' where reservation_id=new.record_id and status='queued';
  if tg_op='UPDATE' and r->>'status'<>oldr->>'status' and r->>'status'='Cancelled' then perform vd_private.enqueue(r,'cancelled',now(),new.record_id||':cancelled:'||new.updated_at::text); end if;
  return new;
 end if;
 if tg_op='INSERT' and exists(select 1 from public.vd_admin_records where kind='rule' and record_id='request' and (body->>'enabled')::boolean and body->>'event'='submission') then
  perform vd_private.enqueue(r,'request',now(),new.record_id||':request');
 end if;
 if tg_op='UPDATE' and coalesce((r->>'paid')::numeric,0)>coalesce((oldr->>'paid')::numeric,0) then
  perform vd_private.enqueue(r,'paid',now(),new.record_id||':paid:'||(r->>'paid'));
  if (r->>'paid')::numeric>=(r->>'price')::numeric+(r->>'fees')::numeric then update public.vd_email_jobs set status='cancelled' where reservation_id=new.record_id and template_id='payment-reminder' and status='queued'; end if;
 end if;
 if r->>'status'='Confirmed' and (tg_op='INSERT' or oldr->>'status' is distinct from 'Confirmed' or r->>'checkin' is distinct from oldr->>'checkin' or r->>'checkout' is distinct from oldr->>'checkout') then
  update public.vd_email_jobs set status='cancelled' where reservation_id=new.record_id and status='queued' and template_id in ('confirmation','reminder-30','reminder-14','welcome','checkin','checkout','thanks','review');
  select body->>'timezone' into tz from public.vd_admin_records where kind='package' and record_id=r->>'packageId';
  if tz is null or not exists(select 1 from pg_timezone_names where name=tz) then tz:='America/New_York'; end if;
  for rule in select record_id,body from public.vd_admin_records where kind='rule' and coalesce((body->>'enabled')::boolean,false) loop
   if rule.record_id='returning' then continue; end if;
   if rule.body->>'event'='confirmation' and rule.record_id='confirmation' then due:=now();
   elsif rule.body->>'event' in ('arrival','departure') and rule.record_id in ('reminder-30','reminder-14','welcome','checkin','checkout','thanks','review') then
    dest_date:=(case when rule.body->>'event'='arrival' then r->>'checkin' else r->>'checkout' end)::date + (rule.body->>'days')::integer;
    due:=(dest_date + time '09:00') at time zone tz;
    if due<=now() then continue; end if;
   else continue; end if;
   schedule_key:=new.record_id||':'||rule.record_id||':'||new.updated_at::text;
   perform vd_private.enqueue(r,rule.record_id,due,schedule_key);
  end loop;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.reschedule_rule()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record; due timestamptz; tz text; event text:=new.body->>'event';
begin
 if new.kind<>'rule' or new.body=old.body then return new; end if;
 if new.record_id not in ('reminder-30','reminder-14','welcome','checkin','checkout','thanks','review') then return new; end if;
 update public.vd_email_jobs set status='cancelled' where status='queued' and template_id=new.record_id;
 if not coalesce((new.body->>'enabled')::boolean,false) or event not in ('arrival','departure') then return new; end if;
 for r in select record_id,body from public.vd_admin_records where kind='reservation' and body->>'status' in ('Confirmed','Checked in','Completed') and body->>'archived' is distinct from 'true' loop
  if exists(select 1 from public.vd_email_jobs where reservation_id=r.record_id and template_id=new.record_id and status in ('sent','sending')) then continue; end if;
  select body->>'timezone' into tz from public.vd_admin_records where kind='package' and record_id=r.body->>'packageId';
  if tz is null or not exists(select 1 from pg_timezone_names where name=tz) then tz:='America/New_York'; end if;
  due:=(((case when event='arrival' then r.body->>'checkin' else r.body->>'checkout' end)::date+(new.body->>'days')::integer)+time '09:00') at time zone tz;
  if due>now() then perform vd_private.enqueue(r.body,new.record_id,due,r.record_id||':'||new.record_id||':rule:'||new.updated_at::text); end if;
 end loop;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.enqueue(r jsonb, t_id text, due timestamp with time zone, key text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t jsonb; message text; subj text; category text;
begin
 if r->>'archived'='true' then return; end if;
 select body into t from public.vd_admin_records where kind='template' and record_id=t_id;
 if t is null or t->>'group' in ('Authentication','Marketing') then raise exception 'Template unavailable for reservation delivery'; end if;
 if coalesce(r->>'email','')='' then raise exception 'Guest email required'; end if;
 if r->>'status' in ('Cancelled','Declined','Expired') and t_id not in ('cancelled','declined','expired') then return; end if;
 if t_id in ('confirmation','welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and r->>'status' not in ('Confirmed','Checked in','Completed') then raise exception 'Confirmed booking required'; end if;
 message:=t->>'body';
 if t_id='welcome' then select coalesce(body->>'content',message) into message from public.vd_admin_records where kind='document' and record_id=r->>'packageId'; message:=coalesce(message,t->>'body'); end if;
 subj:=vd_private.render_text(t->>'subject',r);
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(r->>'id',t_id,r->>'email',subj,vd_private.render_text(message,r),due,key)
 on conflict(dedupe_key) do nothing;
end $function$;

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
 if p_subject is null or length(btrim(p_subject))=0 or length(p_subject)>250 or p_subject ~ '[\r\n]' or p_body is null or length(btrim(p_body))=0 or length(p_body)>30000 then raise exception 'Invalid email text'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation;
 select body into t from public.vd_admin_records where kind='template' and record_id=p_template;
 if r->>'archived'='true' then raise exception 'Archived reservations cannot receive email'; end if;
 if r is null or t is null or t->>'group' in ('Authentication','Marketing') then raise exception 'Reservation or template unavailable'; end if;
 if coalesce(r->>'email','')='' or r->>'email' is distinct from p_recipient then raise exception 'Recipient changed; review again'; end if;
 if r->>'status' in ('Cancelled','Declined','Expired') and p_template not in ('cancelled','declined','expired') then raise exception 'Reservation closed'; end if;
 if p_template in ('confirmation','welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and r->>'status' not in ('Confirmed','Checked in','Completed') then raise exception 'Confirmed booking required'; end if;
 k:=p_reservation||':'||p_template||':reviewed:'||auth.uid()::text||':'||p_request_id;
 perform pg_advisory_xact_lock(hashtext(p_reservation),hashtext(p_template));
 if exists(select 1 from public.vd_email_jobs where dedupe_key=k) then return; end if;
 if exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id=p_template and created_at>now()-interval '1 minute' and status<>'cancelled') then raise exception 'A matching email was recently queued'; end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(p_reservation,p_template,r->>'email',p_subject,p_body,now(),k) on conflict(dedupe_key) do nothing;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_begin_square_attempt(p_order uuid, p_attempt uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare o public.vd_square_orders%rowtype; r record; v_total numeric:=0; v_count int:=0; v_expected int;
begin
 select * into o from public.vd_square_orders where id=p_order;
 if not found or o.status='paid' then raise exception 'Order unavailable'; end if;
 select case when o.admin_reservation_id is not null then 1 else cardinality(o.package_slugs) end into v_expected;
 for r in select ar.body from public.vd_admin_records ar where ar.kind='reservation' and (ar.record_id=o.admin_reservation_id or exists(select 1 from public.vd_checkout_requests q where q.payment_order_id=o.id and q.id::text=ar.record_id)) order by ar.record_id for update of ar loop
 if r.body->>'archived'='true' or r.body->>'status' in ('Cancelled','Canceled','Refunded','Declined','Closed','Expired','Completed') then raise exception 'Reservation unavailable'; end if;
 v_total:=v_total+coalesce((r.body->>'price')::numeric,0)+coalesce((r.body->>'fees')::numeric,0)-coalesce((r.body->>'paid')::numeric,0);
 v_count:=v_count+1;
 end loop;
 if v_count<>v_expected or round(v_total*100)<>o.amount_cents or v_total<=0 then raise exception 'Reservation balance changed'; end if;
 insert into public.vd_square_checkout_attempts(id,order_id) values(p_attempt,p_order);
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_create_admin_square_order(p_reservation text, p_environment text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_body jsonb; v_id uuid; v_amount int;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_reservation,46));
 select body into v_body from public.vd_admin_records where kind='reservation' and record_id=p_reservation for update;
 if not found or v_body->>'archived'='true' or v_body->>'status' in ('Cancelled','Canceled','Refunded','Declined','Closed','Expired','Completed') then raise exception 'Reservation unavailable'; end if;
 if nullif(v_body->>'paymentOrderId','') is not null then
   select id into v_id from public.vd_square_orders where id=(v_body->>'paymentOrderId')::uuid;
   if found then return v_id; end if;
 end if;
 v_amount:=round((coalesce((v_body->>'price')::numeric,0)+coalesce((v_body->>'fees')::numeric,0)-coalesce((v_body->>'paid')::numeric,0))*100);
 if v_amount<=0 then raise exception 'No outstanding balance'; end if;
 select id into v_id from public.vd_square_orders where admin_reservation_id=p_reservation and status<>'paid';
 if found then
   if (select amount_cents from public.vd_square_orders where id=v_id)<>v_amount then raise exception 'Balance changed; reconcile the existing payment request first'; end if;
   return v_id;
 end if;
 v_id:=gen_random_uuid();
 insert into public.vd_square_orders(id,environment,status,amount_cents,package_slugs,line_items,request_hash,visitor_hash,admin_reservation_id)
 values(v_id,p_environment,'pending_link',v_amount,array[]::text[],jsonb_build_array(jsonb_build_object('name','Reservation '||coalesce(v_body->>'reference',p_reservation),'amount_cents',v_amount)),'staff:'||p_reservation,'staff',p_reservation);
 return v_id;
end $function$;

commit;
