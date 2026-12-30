-- Jennifer's explicitly approved password-only Owner exception, restricted to her verified active account.
-- Keep existing role checks, validation, function grants and AAL2 requirement for every other account.
CREATE OR REPLACE FUNCTION vd_private.record_terms(p_reservation text, p_evidence text, p_method text, p_versions jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb; terms record; base_version integer;
begin
 if auth.uid() is null or (auth.jwt()->>'aal' is distinct from 'aal2'
      and not (
        coalesce(auth.jwt()->>'aal','') = 'aal1'
        and auth.uid() = '78db35ca-1fa4-46e4-9054-2594ef51e431'::uuid
        and coalesce(public.vd_staff_role(),'') = 'owner'
        and exists (
          select 1 from auth.users u
          where u.id = auth.uid()
            and lower(u.email) = 'reservations@vacationdestinationsfl.com'
            and u.email_confirmed_at is not null
            and not coalesce(u.is_anonymous,false)
        )
      )) or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
 if char_length(trim(p_evidence))<3 or p_method not in ('Signed document','Verified written acceptance') then raise exception 'Documented acceptance evidence required'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation for update;
 if r is null then raise exception 'Reservation not found'; end if;
 if jsonb_typeof(p_versions) is distinct from 'array' then raise exception 'Accepted policy versions required'; end if;
 for terms in select * from public.vd_public_policies where required and (scope='All destinations' or scope=r->>'packageId') loop
  if not exists(select 1 from jsonb_array_elements(p_versions) offered where offered->>'id'=terms.id and (offered->>'version')::integer=terms.version) then raise exception 'Terms changed while reviewing. Review and record the current versions.'; end if;
  insert into public.vd_policy_acceptances(reservation_id,policy_id,version,method,evidence_reference) values(p_reservation,terms.id,terms.version,p_method,p_evidence) on conflict(reservation_id,policy_id,version) do nothing;
  if terms.id='package-terms' then base_version:=terms.version; end if;
 end loop;
 if base_version is null then raise exception 'Published package terms are required'; end if;
 update public.vd_admin_records set body=body||jsonb_build_object('termsAccepted',true,'termsVersion',base_version,'termsEvidence',p_evidence) where kind='reservation' and record_id=p_reservation;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.vd_reorder_packages(p_ids text[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or (auth.jwt()->>'aal' is distinct from 'aal2'
      and not (
        coalesce(auth.jwt()->>'aal','') = 'aal1'
        and auth.uid() = '78db35ca-1fa4-46e4-9054-2594ef51e431'::uuid
        and coalesce(public.vd_staff_role(),'') = 'owner'
        and exists (
          select 1 from auth.users u
          where u.id = auth.uid()
            and lower(u.email) = 'reservations@vacationdestinationsfl.com'
            and u.email_confirmed_at is not null
            and not coalesce(u.is_anonymous,false)
        )
      ))
    or coalesce(public.vd_staff_role(),'') not in ('owner','manager')
 then raise exception 'Manager permission required'; end if;
 perform pg_advisory_xact_lock(183741,5);
 if p_ids is null or cardinality(p_ids)<>(select count(*) from public.vd_admin_records where kind='package')
  or cardinality(p_ids)<>(select count(distinct id) from unnest(p_ids) id)
  or exists(select 1 from unnest(p_ids) x where not exists(select 1 from public.vd_admin_records where kind='package' and record_id=x)) then raise exception 'Package list changed; reload and try again'; end if;
 update public.vd_admin_records p set body=jsonb_set(body,'{sortOrder}',to_jsonb((x.ord-1)::integer),true)
 from unnest(p_ids) with ordinality x(id,ord) where p.kind='package' and p.record_id=x.id;
end $function$;

CREATE OR REPLACE FUNCTION vd_private.manual_email(p_reservation text, p_template text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb;
begin
 if auth.uid() is null or (auth.jwt()->>'aal' is distinct from 'aal2'
      and not (
        coalesce(auth.jwt()->>'aal','') = 'aal1'
        and auth.uid() = '78db35ca-1fa4-46e4-9054-2594ef51e431'::uuid
        and coalesce(public.vd_staff_role(),'') = 'owner'
        and exists (
          select 1 from auth.users u
          where u.id = auth.uid()
            and lower(u.email) = 'reservations@vacationdestinationsfl.com'
            and u.email_confirmed_at is not null
            and not coalesce(u.is_anonymous,false)
        )
      )) or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation;
 if r is null then raise exception 'Reservation not found'; end if;
 if p_template in ('payment','payment-reminder') or (p_template='confirmation' and (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0))) then raise exception 'Review this email with a verified payment link first'; end if;
 if p_template in ('welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and (coalesce((r->>'paid')::numeric,0)<coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0)) then raise exception 'Complete payment before sending travel instructions'; end if;
 if exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id=p_template and created_at>now()-interval '1 minute' and status <> 'cancelled') then raise exception 'A matching email was recently queued'; end if;
 perform vd_private.enqueue(r,p_template,now(),p_reservation||':'||p_template||':manual:'||gen_random_uuid()::text);
end $function$;

CREATE OR REPLACE FUNCTION vd_private.vd_queue_reviewed_email_at(p_reservation text, p_template text, p_subject text, p_body text, p_request_id text, p_recipient text, p_due_at timestamp with time zone)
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
    or (auth.jwt()->>'aal' is distinct from 'aal2'
      and not (
        coalesce(auth.jwt()->>'aal','') = 'aal1'
        and auth.uid() = '78db35ca-1fa4-46e4-9054-2594ef51e431'::uuid
        and coalesce(public.vd_staff_role(),'') = 'owner'
        and exists (
          select 1 from auth.users u
          where u.id = auth.uid()
            and lower(u.email) = 'reservations@vacationdestinationsfl.com'
            and u.email_confirmed_at is not null
            and not coalesce(u.is_anonymous,false)
        )
      ))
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

  if p_due_at is not null and (not isfinite(p_due_at) or p_due_at<=now()) then
    raise exception 'Scheduled send time must be in the future';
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
    coalesce(p_due_at,now()),
    k
  )
  on conflict (dedupe_key) do nothing;
end
$function$;

CREATE OR REPLACE FUNCTION vd_private.vd_manage_scheduled_email(p_job_id uuid, p_action text, p_expected_due_at timestamp with time zone, p_expected_subject text, p_expected_body text, p_subject text, p_body text, p_due_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  job public.vd_email_jobs%rowtype;
  r jsonb;
  t jsonb;
  p_reservation text;
  p_template text;
  p_recipient text;
  balance_due numeric;
  payment_start integer;
  payment_block text;
begin
  if auth.uid() is null
    or (auth.jwt()->>'aal' is distinct from 'aal2'
      and not (
        coalesce(auth.jwt()->>'aal','') = 'aal1'
        and auth.uid() = '78db35ca-1fa4-46e4-9054-2594ef51e431'::uuid
        and coalesce(public.vd_staff_role(),'') = 'owner'
        and exists (
          select 1 from auth.users u
          where u.id = auth.uid()
            and lower(u.email) = 'reservations@vacationdestinationsfl.com'
            and u.email_confirmed_at is not null
            and not coalesce(u.is_anonymous,false)
        )
      ))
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


  if p_action is null or p_action not in ('edit','cancel') then
    raise exception 'Invalid email action';
  end if;
  select * into job from public.vd_email_jobs where id=p_job_id for update;
  if not found then raise exception 'Email not found. Refresh the message list.'; end if;
  if job.status<>'queued' or job.attempts<>0 or job.provider_id is not null or job.lease_until is not null then
    raise exception 'This email is no longer editable. Delivery has started or the email was cancelled. Refresh the message list.';
  end if;
  if job.due_at is distinct from p_expected_due_at
    or job.subject is distinct from p_expected_subject
    or job.body is distinct from p_expected_body then
    raise exception 'This email was changed by someone else. Refresh and review it again.';
  end if;

  if p_action='cancel' then
    update public.vd_email_jobs set status='cancelled', lease_until=null, last_error=null where id=job.id;
    return;
  end if;
  if p_due_at is null or not isfinite(p_due_at) or p_due_at<=clock_timestamp() then
    raise exception 'Scheduled send time must be in the future';
  end if;
  p_reservation:=job.reservation_id;
  p_template:=job.template_id;
  p_recipient:=job.recipient;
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


  -- A generated checkout block is kept intact, including the verified amount.
  payment_start:=strpos(job.body,E'\n\nSecure payment\n');
  if left(job.body,length(E'Secure payment\n'))=E'Secure payment\n' then
    payment_block:=job.body;
  elsif payment_start>0 then
    payment_block:=substring(job.body from payment_start+2);
  end if;
  if payment_block is not null and right(p_body,length(payment_block)) is distinct from payment_block then
    raise exception 'Keep the secure payment details unchanged. Cancel this email and generate a new payment link if needed.';
  end if;
  update public.vd_email_jobs set subject=p_subject, body=p_body, due_at=p_due_at
  where id=job.id;
end
$function$;
