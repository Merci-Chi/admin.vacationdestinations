-- Edit or cancel the existing email job, never create another.
-- Serialize with the worker's FOR UPDATE SKIP LOCKED claim. Preserve the recipient,
-- reservation, template, deduplication key and delivery history.
CREATE OR REPLACE FUNCTION vd_private.vd_manage_scheduled_email(
  p_job_id uuid, p_action text, p_expected_due_at timestamptz,
  p_expected_subject text, p_expected_body text,
  p_subject text, p_body text, p_due_at timestamptz
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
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

CREATE OR REPLACE FUNCTION public.vd_manage_scheduled_email(
  p_job_id uuid, p_action text, p_expected_due_at timestamptz,
  p_expected_subject text, p_expected_body text,
  p_subject text, p_body text, p_due_at timestamptz
) RETURNS void LANGUAGE sql SECURITY INVOKER SET search_path TO ''
AS $function$ SELECT vd_private.vd_manage_scheduled_email(p_job_id,p_action,p_expected_due_at,p_expected_subject,p_expected_body,p_subject,p_body,p_due_at) $function$;

REVOKE ALL ON FUNCTION vd_private.vd_manage_scheduled_email(uuid,text,timestamptz,text,text,text,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION vd_private.vd_manage_scheduled_email(uuid,text,timestamptz,text,text,text,text,timestamptz) TO authenticated;
REVOKE ALL ON FUNCTION public.vd_manage_scheduled_email(uuid,text,timestamptz,text,text,text,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.vd_manage_scheduled_email(uuid,text,timestamptz,text,text,text,text,timestamptz) TO authenticated;
