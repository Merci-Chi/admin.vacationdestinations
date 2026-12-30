-- Client Sites only. Permit confirmed resort bookings with an outstanding balance; keep reviewed payment link checks and paid-only travel automation.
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
   or (b->>'status' in ('Checked in','Completed') and (b->>'paid')::numeric < (b->>'price')::numeric + (b->>'fees')::numeric)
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
declare r jsonb:=new.body; oldr jsonb; rule record; due timestamptz; tz text; dest_date date; schedule_key text; paid_in_full boolean; was_paid_in_full boolean:=false;
begin
 if new.kind<>'reservation' then return new; end if;
 if tg_op='UPDATE' then oldr:=old.body; end if;
 paid_in_full:=not (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0));
 if oldr is not null then was_paid_in_full:=coalesce((oldr->>'paid')::numeric,0)>=coalesce((oldr->>'price')::numeric,0)+coalesce((oldr->>'fees')::numeric,0); end if;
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
  if paid_in_full then update public.vd_email_jobs set status='cancelled' where reservation_id=new.record_id and template_id in ('payment','payment-reminder') and status='queued'; end if;
 end if;
 if r->>'status'='Confirmed' and (tg_op='INSERT' or oldr->>'status' is distinct from 'Confirmed' or r->>'checkin' is distinct from oldr->>'checkin' or r->>'checkout' is distinct from oldr->>'checkout' or paid_in_full is distinct from was_paid_in_full) then
  update public.vd_email_jobs set status='cancelled' where reservation_id=new.record_id and status='queued' and template_id in ('confirmation','reminder-30','reminder-14','welcome','checkin','checkout','thanks','review');
  -- An unpaid resort booking requires a reviewed confirmation containing a verified payment link.
  -- Defer travel automations until payment is verified in full.
  if not paid_in_full then return new; end if;
  select body->>'timezone' into tz from public.vd_admin_records where kind='package' and record_id=r->>'packageId';
  if tz is null or not exists(select 1 from pg_timezone_names where name=tz) then tz:='America/New_York'; end if;
  for rule in select record_id,body from public.vd_admin_records where kind='rule' and coalesce((body->>'enabled')::boolean,false) loop
   if rule.record_id='returning' then continue; end if;
   if rule.body->>'event'='confirmation' and rule.record_id='confirmation' then
    if oldr->>'status'='Confirmed' and not was_paid_in_full and oldr->>'checkin' is not distinct from r->>'checkin' and oldr->>'checkout' is not distinct from r->>'checkout' and exists(select 1 from public.vd_email_jobs where reservation_id=new.record_id and template_id='confirmation' and status in ('sent','sending')) then continue; end if;
    due:=now();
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
 for r in select record_id,body from public.vd_admin_records where kind='reservation' and body->>'status' in ('Confirmed','Checked in','Completed') and body->>'archived' is distinct from 'true' and coalesce((body->>'paid')::numeric,0)>=coalesce((body->>'price')::numeric,0)+coalesce((body->>'fees')::numeric,0) loop
  if exists(select 1 from public.vd_email_jobs where reservation_id=r.record_id and template_id=new.record_id and status in ('sent','sending')) then continue; end if;
  select body->>'timezone' into tz from public.vd_admin_records where kind='package' and record_id=r.body->>'packageId';
  if tz is null or not exists(select 1 from pg_timezone_names where name=tz) then tz:='America/New_York'; end if;
  due:=(((case when event='arrival' then r.body->>'checkin' else r.body->>'checkout' end)::date+(new.body->>'days')::integer)+time '09:00') at time zone tz;
  if due>now() then perform vd_private.enqueue(r.body,new.record_id,due,r.record_id||':'||new.record_id||':rule:'||new.updated_at::text); end if;
 end loop;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.vd_queue_reviewed_email(p_reservation text, p_template text, p_subject text, p_body text, p_request_id text, p_recipient text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r jsonb;
  t jsonb;
  k text;
  balance_due numeric;
begin
  if auth.uid() is null
    or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2')
    or not exists (
      select 1
      from public.vd_staff
      where user_id = auth.uid()
      and active
      and role in ('owner', 'manager', 'agent')
    )
  then
    raise exception 'Staff permission required';
  end if;

  if p_request_id is null
    or p_request_id !~ '^[A-Za-z0-9-]{8,100}$'
  then
    raise exception 'Invalid request ID';
  end if;

  if p_subject is null
    or length(btrim(p_subject)) = 0
    or length(p_subject) > 250
    or position(chr(10) in p_subject) > 0
    or position(chr(13) in p_subject) > 0
    or p_body is null
    or length(btrim(p_body)) = 0
    or length(p_body) > 30000
  then
    raise exception 'Invalid email text';
  end if;

  select body into r
  from public.vd_admin_records
  where kind = 'reservation'
  and record_id = p_reservation;

  select body into t
  from public.vd_admin_records
  where kind = 'template'
  and record_id = p_template;

  if r->>'archived' = 'true' then
    raise exception 'Archived reservations cannot receive email';
  end if;

  if r is null or t is null
    or t->>'group' in ('Authentication', 'Marketing')
  then
    raise exception 'Reservation or template unavailable';
  end if;

  if coalesce(r->>'email', '') = ''
    or r->>'email' is distinct from p_recipient
  then
    raise exception 'Recipient changed; review again';
  end if;

  if r->>'status' in ('Cancelled', 'Declined', 'Expired')
    and p_template not in ('cancelled', 'declined', 'expired')
  then
    raise exception 'Reservation closed';
  end if;

  if p_template in (
    'confirmation', 'welcome', 'checkin',
    'reminder-30', 'reminder-14', 'checkout',
    'presentation', 'thanks', 'review', 'updated'
  )
  and r->>'status' not in (
    'Confirmed', 'Checked in', 'Completed'
  )
  then
    raise exception 'Confirmed booking required';
  end if;

  balance_due:=greatest(0,coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0)-coalesce((r->>'paid')::numeric,0));
  if p_template in ('payment','payment-reminder') and balance_due<=0 then
    raise exception 'No outstanding balance';
  end if;
  if p_template in ('welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and balance_due>0 then
    raise exception 'Complete payment before sending travel instructions';
  end if;
  if p_template='confirmation' and balance_due<=0 and p_body ~* 'https://([[:alnum:]-]+\.)*(square\.link|square\.site|squareup\.com|squareupsandbox\.com)([:/]|$)' then
    raise exception 'Payment is complete; send the confirmation without a payment link';
  end if;
  if p_template in ('payment','payment-reminder') or (p_template='confirmation' and balance_due>0) then
    if not exists (
      select 1
      from public.vd_square_orders o
      where o.status = 'pending_payment'
      and o.environment = 'production'
      and o.payment_url is not null
      and exists (select 1 from regexp_matches(p_body, 'https://[^[:space:]<>"'']+', 'g') as m(url) where m.url[1]=o.payment_url)
      and (
        o.admin_reservation_id = p_reservation
        or exists (
          select 1
          from public.vd_checkout_requests q
          where q.payment_order_id = o.id
          and q.id::text = p_reservation
        )
      )
    )
    then
      raise exception
        'Generate or refresh a secure payment link for this reservation before sending';
    end if;
  end if;

  k := p_reservation || ':' || p_template
    || ':reviewed:' || auth.uid()::text
    || ':' || p_request_id;

  perform pg_advisory_xact_lock(
    hashtext(p_reservation),
    hashtext(p_template)
  );

  if exists (
    select 1 from public.vd_email_jobs
    where dedupe_key = k
  ) then
    return;
  end if;

  if p_template='confirmation' and exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id='confirmation' and status in ('queued','sending')) then
    raise exception 'A reservation confirmation is already queued for delivery';
  end if;

  if exists (
    select 1 from public.vd_email_jobs
    where reservation_id = p_reservation
    and template_id = p_template
    and created_at > now() - interval '1 minute'
    and status <> 'cancelled'
  ) then
    raise exception 'A matching email was recently queued';
  end if;

  insert into public.vd_email_jobs (
    reservation_id,
    template_id,
    recipient,
    subject,
    body,
    due_at,
    dedupe_key
  )
  values (
    p_reservation,
    p_template,
    r->>'email',
    p_subject,
    p_body,
    now(),
    k
  )
  on conflict (dedupe_key) do nothing;
end
$function$;

CREATE OR REPLACE FUNCTION vd_private.manual_email(p_reservation text, p_template text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation;
 if r is null then raise exception 'Reservation not found'; end if;
 if p_template in ('payment','payment-reminder') or (p_template='confirmation' and (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0))) then raise exception 'Review this email with a verified payment link first'; end if;
 if p_template in ('welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0)) then raise exception 'Complete payment before sending travel instructions'; end if;
 if exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id=p_template and created_at>now()-interval '1 minute' and status <> 'cancelled') then raise exception 'A matching email was recently queued'; end if;
 perform vd_private.enqueue(r,p_template,now(),p_reservation||':'||p_template||':manual:'||gen_random_uuid()::text);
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
 if t_id in ('payment','payment-reminder') or (t_id='confirmation' and (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0))) then raise exception 'Review this email with a verified payment link first'; end if;
 if t_id in ('welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0)) then return; end if;
 message:=t->>'body';
 if t_id='welcome' then select coalesce(body->>'content',message) into message from public.vd_admin_records where kind='document' and record_id=r->>'packageId'; message:=coalesce(message,t->>'body'); end if;
 subj:=vd_private.render_text(t->>'subject',r);
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(r->>'id',t_id,r->>'email',subj,vd_private.render_text(message,r),due,key)
 on conflict(dedupe_key) do nothing;
end $function$;
