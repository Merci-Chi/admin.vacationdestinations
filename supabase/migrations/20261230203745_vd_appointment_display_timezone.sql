-- Record the guest's chosen IANA time zone for appointment email notices.
-- No change to UTC slot identity, Google free/busy filtering, or existing booking RPC.
ALTER TABLE public.vd_inquiries ADD COLUMN appointment_timezone text
 CHECK (appointment_timezone IS NULL OR length(appointment_timezone) BETWEEN 1 AND 100);
CREATE POLICY vd_inquiries_public_no_appointment_timezone ON public.vd_inquiries AS RESTRICTIVE FOR INSERT TO anon WITH CHECK (appointment_timezone IS NULL);
CREATE OR REPLACE FUNCTION vd_private.call_notice(p_slot vd_call_slots, p_email text, p_kind text, p_due timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare stamp text; eastern_stamp text; title text; msg text; method text; label text; guest_zone text; zone_label text; offset_minutes integer; offset_label text;
begin
 if nullif(btrim(p_email),'') is null then return;end if;
 select coalesce(contact_preference,'call'),package_interest,appointment_timezone into method,label,guest_zone from public.vd_inquiries where id=p_slot.inquiry_id;
 if guest_zone is null or not exists(select 1 from pg_catalog.pg_timezone_names where name=guest_zone) then guest_zone:='America/New_York'; end if;
 eastern_stamp:=to_char(p_slot.starts_at at time zone 'America/New_York','FMDay, FMMonth FMDD, YYYY "at" FMHH12:MI AM')||' Eastern Time';
 offset_minutes:=extract(epoch from ((p_slot.starts_at at time zone guest_zone)-(p_slot.starts_at at time zone 'UTC')))::integer/60;
 offset_label:='UTC'||case when offset_minutes<0 then '-' else '+' end||lpad((abs(offset_minutes)/60)::text,2,'0')||':'||lpad((abs(offset_minutes)%60)::text,2,'0');
 zone_label:=case guest_zone
  when 'America/New_York' then 'Eastern Time'
  when 'America/Chicago' then 'Central Time'
  when 'America/Denver' then 'Mountain Time'
  when 'America/Los_Angeles' then 'Pacific Time'
  when 'America/Phoenix' then 'Mountain Standard Time'
  when 'America/Regina' then 'Central Standard Time'
  when 'America/Anchorage' then 'Alaska Time'
  when 'Pacific/Honolulu' then 'Hawaii Standard Time'
  when 'America/Halifax' then 'Atlantic Time'
  when 'America/St_Johns' then 'Newfoundland Time'
  when 'America/Puerto_Rico' then 'Atlantic Standard Time'
  when 'Europe/London' then 'United Kingdom Time'
  when 'Europe/Paris' then 'Central European Time'
  when 'Asia/Kolkata' then 'India Standard Time'
  when 'Asia/Calcutta' then 'India Standard Time'
  when 'Asia/Tokyo' then 'Japan Standard Time'
  when 'Australia/Sydney' then 'Australian Eastern Time'
  when 'Australia/Brisbane' then 'Australian Eastern Standard Time'
  when 'Pacific/Auckland' then 'New Zealand Time'
  else 'your local time' end;
 stamp:=to_char(p_slot.starts_at at time zone guest_zone,'FMDay, FMMonth FMDD, YYYY "at" FMHH12:MI AM')||' '||zone_label||' ('||offset_label||')';
 if guest_zone<>'America/New_York' then stamp:=stamp||' ['||eastern_stamp||']'; end if;
 method:=case method when 'text' then 'text message' when 'email' then 'email' else 'phone call' end;
 if p_kind='call-confirmation' then title:='Your Vacation Destinations appointment is booked';msg:='Your appointment is confirmed for '||stamp||'. Jennifer or our team will contact you by '||method||'. This is a consultation, not a confirmed resort reservation.';
 elsif p_kind='call-reminder' then title:='Reminder: your Vacation Destinations appointment';msg:='Your appointment is on '||stamp||'. Your preferred contact method is '||method||'. We look forward to helping with your vacation.';
 elsif p_kind='call-cancelled' then title:='Your Vacation Destinations appointment was cancelled';msg:='Your appointment for '||stamp||' was cancelled. Please visit Book Now to choose another available time or call (863) 345-0578.';
 else raise exception 'Unsupported appointment notice';end if;
 if nullif(btrim(label),'') is not null then msg:=msg||E'\n\nPackage or destination: '||label;end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(p_slot.inquiry_id::text,p_kind,p_email,title,msg,p_due,p_slot.id::text||':'||p_kind) on conflict(dedupe_key) do nothing;
end $function$;
CREATE OR REPLACE FUNCTION public.vd_book_appointment_in_zone(p_slot uuid, p_name text, p_email text, p_phone text, p_interest text, p_preference text, p_package_id text, p_timezone text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
declare s public.vd_call_slots;i uuid;offer public.vd_public_packages%rowtype;label text:=coalesce(btrim(p_interest),'');email_normal text:=lower(btrim(coalesce(p_email,'')));phone_digits text:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');phone_value text:='';
begin
 if p_timezone is null or length(p_timezone)>100 or not exists(select 1 from pg_catalog.pg_timezone_names where name=p_timezone) then raise exception 'Invalid time zone'; end if;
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
 insert into public.vd_inquiries(name,email,phone,package_interest,package_id,contact_preference,appointment_timezone,source,is_callback,status,follow_up)
 values(btrim(p_name),email_normal,phone_value,label,p_package_id,p_preference,p_timezone,'Website',false,'New',(s.starts_at at time zone 'America/New_York')::date) returning id into i;
 update public.vd_call_slots set status='booked',inquiry_id=i where id=p_slot returning * into s;
 if email_normal<>'' then
  perform vd_private.call_notice(s,email_normal,'call-confirmation',now());
  if s.starts_at>now()+interval '2 hours' then perform vd_private.call_notice(s,email_normal,'call-reminder',s.starts_at-interval '1 hour');end if;
 end if;
 return jsonb_build_object('id',s.id,'starts_at',s.starts_at,'ends_at',s.ends_at,'package_id',p_package_id,'package_title',label,'contact_preference',p_preference,'timezone',p_timezone,'email_confirmation',email_normal<>'');
end $function$;
REVOKE ALL ON FUNCTION public.vd_book_appointment_in_zone(uuid,text,text,text,text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.vd_book_appointment_in_zone(uuid,text,text,text,text,text,text,text) TO service_role;
