-- Preferences are optional for historic inquiries; new appointments set call/text/email.
alter table public.vd_inquiries add column contact_preference text
 check(contact_preference is null or contact_preference in ('call','text','email'));
-- Retain all existing phone validation, and allow a blank phone only for email-only non-callback bookings.
alter table public.vd_inquiries add constraint vd_inquiries_phone_preference_check check(
 (phone ~ '^[+]?[0-9 ().-]{7,25}$' and length(regexp_replace(phone,'[^0-9]','','g')) between 10 and 15)
 or (phone='' and contact_preference='email' and not is_callback));
alter table public.vd_inquiries add constraint vd_inquiries_preferred_email_check
 check(contact_preference is distinct from 'email' or email<>'');
alter table public.vd_inquiries drop constraint vd_inquiries_phone_check;
create policy vd_inquiries_public_no_contact_preference on public.vd_inquiries as restrictive for insert to anon
 with check(contact_preference is null);

-- Keep the existing email dedupe identifiers so cancellation and reminder workers remain compatible.
create or replace function vd_private.call_notice(p_slot public.vd_call_slots,p_email text,p_kind text,p_due timestamptz) returns void
language plpgsql security definer set search_path='' as $$
declare stamp text:=to_char(p_slot.starts_at at time zone 'America/New_York','FMDay, FMMonth FMDD, YYYY "at" FMHH12:MI AM')||' Eastern time'; title text; msg text; method text; label text;
begin
 if nullif(btrim(p_email),'') is null then return;end if;
 select coalesce(contact_preference,'call'),package_interest into method,label from public.vd_inquiries where id=p_slot.inquiry_id;
 method:=case method when 'text' then 'text message' when 'email' then 'email' else 'phone call' end;
 if p_kind='call-confirmation' then title:='Your Vacation Destinations appointment is booked';msg:='Your appointment is confirmed for '||stamp||'. Jennifer or our team will contact you by '||method||'. This is a consultation, not a confirmed resort reservation.';
 elsif p_kind='call-reminder' then title:='Reminder: your Vacation Destinations appointment';msg:='Your appointment is on '||stamp||'. Your preferred contact method is '||method||'. We look forward to helping with your vacation.';
 elsif p_kind='call-cancelled' then title:='Your Vacation Destinations appointment was cancelled';msg:='Your appointment for '||stamp||' was cancelled. Please visit Book Now to choose another available time or call (863) 345-0578.';
 else raise exception 'Unsupported appointment notice';end if;
 if nullif(btrim(label),'') is not null then msg:=msg||E'\n\nPackage or destination: '||label;end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(p_slot.inquiry_id::text,p_kind,p_email,title,msg,p_due,p_slot.id::text||':'||p_kind) on conflict(dedupe_key) do nothing;
end $$;

create function public.vd_book_appointment(p_slot uuid,p_name text,p_email text,p_phone text,p_interest text,p_preference text,p_package_id text default null)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare s public.vd_call_slots;i uuid;offer public.vd_public_packages%rowtype;label text:=coalesce(btrim(p_interest),'');email_normal text:=lower(btrim(coalesce(p_email,'')));phone_digits text:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');phone_value text:='';
begin
 if p_slot is null or p_name is null or length(btrim(p_name)) not between 1 and 120 or p_preference is null or p_preference not in ('call','text','email') or length(label)>160
 or length(email_normal)>254 or (email_normal<>'' and email_normal !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$')
 or (p_preference='email' and email_normal='')
 or (p_preference in ('call','text') and phone_digits='')
 or (coalesce(p_phone,'')<>'' and (length(phone_digits) not between 10 and 15 or p_phone !~ '^[+]?[0-9 ().-]{7,25}$')) then raise exception 'Invalid contact details';end if;
 if phone_digits<>'' then
  if length(phone_digits)=10 and left(coalesce(p_phone,''),1)<>'+' then phone_digits:='1'||phone_digits;end if;
  phone_value:=case when length(phone_digits)=11 and left(phone_digits,1)='1' then '+1('||substr(phone_digits,2,3)||')'||substr(phone_digits,5,3)||'-'||substr(phone_digits,8,4) else '+'||phone_digits end;
 end if;
 if p_package_id is not null then
  if p_package_id !~ '^[a-z0-9_-]{2,100}$' then raise exception 'This package is no longer available';end if;
  select * into offer from public.vd_public_packages where id=p_package_id;
  if not found then raise exception 'This package is no longer available';end if;
  label:=offer.title;
  if nullif(btrim(offer.variant),'') is not null and position(lower(btrim(offer.variant)) in lower(label))=0 then label:=label||' · '||btrim(offer.variant);end if;
  label:=left(label,160);
 end if;
 perform pg_advisory_xact_lock_shared(721604230);
 if email_normal<>'' then perform pg_advisory_xact_lock(hashtextextended(email_normal,17));end if;
 if phone_digits<>'' then perform pg_advisory_xact_lock(hashtextextended(phone_digits,18));end if;
 select * into s from public.vd_call_slots where id=p_slot for update;
 if not found or s.status<>'open' or s.starts_at<=now()+interval '15 minutes' or s.starts_at>now()+interval '90 days' or not vd_private.call_slot_free(s.starts_at,s.ends_at) then raise exception 'This appointment is no longer available';end if;
 if exists(select 1 from public.vd_call_slots c join public.vd_inquiries q on q.id=c.inquiry_id where c.status='booked' and c.starts_at>now() and (
 (email_normal<>'' and lower(q.email)=email_normal) or
 (phone_digits<>'' and phone_digits=case when length(regexp_replace(q.phone,'[^0-9]','','g'))=10 and left(q.phone,1)<>'+' then '1'||regexp_replace(q.phone,'[^0-9]','','g') else regexp_replace(q.phone,'[^0-9]','','g') end))) then raise exception 'An appointment is already booked for these contact details';end if;
 insert into public.vd_inquiries(name,email,phone,package_interest,package_id,contact_preference,source,is_callback,status,follow_up)
 values(btrim(p_name),email_normal,phone_value,label,p_package_id,p_preference,'Website',false,'New',(s.starts_at at time zone 'America/New_York')::date) returning id into i;
 update public.vd_call_slots set status='booked',inquiry_id=i where id=p_slot returning * into s;
 if email_normal<>'' then
  perform vd_private.call_notice(s,email_normal,'call-confirmation',now());
  if s.starts_at>now()+interval '2 hours' then perform vd_private.call_notice(s,email_normal,'call-reminder',s.starts_at-interval '1 hour');end if;
 end if;
 return jsonb_build_object('id',s.id,'starts_at',s.starts_at,'ends_at',s.ends_at,'package_id',p_package_id,'package_title',label,'contact_preference',p_preference,'email_confirmation',email_normal<>'');
end $$;
revoke all on function public.vd_book_appointment(uuid,text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.vd_book_appointment(uuid,text,text,text,text,text,text) to service_role;

alter table public.vd_inquiries add constraint vd_inquiries_blank_phone_email_only check(phone<>'' or contact_preference is not distinct from 'email');