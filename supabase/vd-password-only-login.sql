-- Vacation Destinations only: accept a verified first-factor session or existing verified MFA session.
-- Keep the existing authenticated roles, staff membership, role and setup checks.
BEGIN;
ALTER POLICY "vd_records_insert" ON "public"."vd_admin_records" WITH CHECK (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND ((( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text])) OR ((kind = 'reservation'::text) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = 'agent'::text)))));

ALTER POLICY "vd_records_read" ON "public"."vd_admin_records" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_records_update" ON "public"."vd_admin_records" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND ((( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text])) OR ((kind = 'reservation'::text) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = 'agent'::text))))) WITH CHECK (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND ((( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text])) OR ((kind = 'reservation'::text) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = 'agent'::text)))));

ALTER POLICY "vd_audit_staff" ON "public"."vd_audit_log" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text]))));

ALTER POLICY "vd_calendar_state_staff" ON "public"."vd_calendar_state" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_call_availability_staff" ON "public"."vd_call_availability" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_call_overrides_staff" ON "public"."vd_call_day_overrides" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_call_staff" ON "public"."vd_call_slots" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_email_read" ON "public"."vd_email_jobs" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_inquiries_read" ON "public"."vd_inquiries" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_inquiries_staff_insert" ON "public"."vd_inquiries" WITH CHECK (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text])) AND (NOT is_callback)));

ALTER POLICY "vd_inquiries_staff_update" ON "public"."vd_inquiries" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text])))) WITH CHECK (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text]))));

ALTER POLICY "vd_integration_status_staff_read" ON "public"."vd_integration_status" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_acceptances_staff" ON "public"."vd_policy_acceptances" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) IS NOT NULL)));

ALTER POLICY "vd_versions_staff" ON "public"."vd_policy_versions" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) IS NOT NULL)));

ALTER POLICY "vd_push_own" ON "public"."vd_push_subscriptions" USING (((user_id = ( SELECT auth.uid() AS uid)) AND (( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text])))) WITH CHECK (((user_id = ( SELECT auth.uid() AS uid)) AND (( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_contact_manage" ON "public"."vd_website_contact" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text])))) WITH CHECK (((id = 1) AND (( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text]))));

ALTER POLICY "vd_event_staff" ON "public"."vd_website_events" USING (((( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text, 'agent'::text, 'viewer'::text]))));

ALTER POLICY "vd_package_media_upload" ON "storage"."objects" WITH CHECK (((bucket_id = 'vd-package-media'::text) AND ((storage.foldername(name))[1] = 'packages'::text) AND (( SELECT (auth.jwt() ->> 'aal'::text)) IN ('aal1'::text, 'aal2'::text)) AND (( SELECT public.vd_staff_role() AS vd_staff_role) = ANY (ARRAY['owner'::text, 'manager'::text]))));

CREATE OR REPLACE FUNCTION public.vd_cancel_call_email(p_job_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent') then raise exception 'Staff access required'; end if;
 update public.vd_email_jobs set status='cancelled' where id=p_job_id and template_id like 'call-%' and status='queued' and attempts=0 and lease_until is null and provider_id is null;
 if not found then raise exception 'This message can no longer be cancelled'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_manage_call_slot(p_action text, p_id uuid DEFAULT NULL::uuid, p_start timestamp with time zone DEFAULT NULL::timestamp with time zone, p_end timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.vd_call_slots; email_addr text;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent') then raise exception 'Staff access required'; end if;
 perform pg_advisory_xact_lock(721604230);
 if p_action='create' then
  if public.vd_staff_role() not in ('owner','manager') or p_start is null or p_end is null or p_start<=now()+interval '15 minutes' or p_start>=now()+interval '90 days' or p_end<=p_start or p_end>p_start+interval '2 hours' then raise exception 'Publish a future slot (up to 90 days ahead and 2 hours long)'; end if;
  if extract(minute from p_start at time zone 'America/New_York')::int%15<>0 or extract(second from p_start)<>0 or extract(epoch from p_end-p_start)::int%900<>0 then raise exception 'Use quarter-hour start times and durations';end if;
  insert into public.vd_call_slots(starts_at,ends_at) values(p_start,p_end) returning id into p_id; return p_id;
 end if;
 select * into s from public.vd_call_slots where id=p_id for update;
 if not found then raise exception 'Slot not found'; end if;
 if p_action='cancel' and s.status in ('open','booked') then
  update public.vd_call_slots set status='cancelled' where id=p_id;
  if s.inquiry_id is not null then
   update public.vd_email_jobs set status='cancelled' where reservation_id=s.inquiry_id::text and template_id in ('call-confirmation','call-reminder') and status='queued';
   select email into email_addr from public.vd_inquiries where id=s.inquiry_id;
   perform vd_private.call_notice(s,email_addr,'call-cancelled',now());
  end if;
 elsif p_action='complete' and s.status='booked' and s.starts_at<=now() then
  update public.vd_call_slots set status='completed' where id=p_id;
  update public.vd_email_jobs set status='cancelled' where reservation_id=s.inquiry_id::text and template_id='call-reminder' and status='queued';
 else raise exception 'Invalid appointment action'; end if;
 return p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_push_public_key()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent','viewer') then raise exception 'Staff access required'; end if;
 return (select public_key from public.vd_push_keys where id=1);
end $function$;

CREATE OR REPLACE FUNCTION public.vd_queue_call_message(p_inquiry uuid, p_subject text, p_body text, p_request_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare email_addr text; jid uuid;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent') then raise exception 'Staff access required'; end if;
 if p_request_id is null or length(trim(coalesce(p_subject,''))) not between 1 and 250 or length(trim(coalesce(p_body,''))) not between 1 and 30000 then raise exception 'Subject and message required'; end if;
 select q.email into email_addr from public.vd_inquiries q join public.vd_call_slots s on s.inquiry_id=q.id where q.id=p_inquiry;
 if email_addr is null or email_addr='' then raise exception 'Appointment email address unavailable'; end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,dedupe_key)
 values(p_inquiry::text,'call-manual',email_addr,trim(p_subject),trim(p_body),p_inquiry::text||':call-manual:'||p_request_id::text) on conflict(dedupe_key) do nothing returning id into jid;
 return jid;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_save_call_availability(p_weekly jsonb, p_duration integer, p_expected_revision bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d int; rev bigint;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager') then raise exception 'Owner or manager access required';end if;
 if p_duration is null or p_duration not between 15 and 120 or p_duration%15<>0 or jsonb_typeof(p_weekly)<>'object' or p_weekly is null or (select count(*) from jsonb_object_keys(p_weekly))<>7 then raise exception 'Invalid weekly availability or duration';end if;
 for d in 0..6 loop perform vd_private.validate_call_windows(p_weekly->d::text);end loop;
 perform pg_advisory_xact_lock(721604230);
 update public.vd_call_availability set weekly=p_weekly,duration_minutes=p_duration,revision=revision+1,updated_at=now() where id=1 and revision=p_expected_revision returning revision into rev;
 if rev is null then raise exception 'Availability changed in another session. Refresh and try again';end if;
 perform vd_private.refresh_call_slots();
 return rev;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_send_test_push()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n integer;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent','viewer') then raise exception 'Staff access required'; end if;
 if exists(select 1 from public.vd_push_jobs j join public.vd_push_subscriptions s on s.id=j.subscription_id where s.user_id=auth.uid() and j.title='Test notification' and j.created_at>now()-interval '1 minute') then raise exception 'Wait a minute before sending another test'; end if;
 insert into public.vd_push_jobs(subscription_id,title,body,route)
 select id,'Test notification','Your Vacation Destinations notifications are working.','dashboard' from public.vd_push_subscriptions where user_id=auth.uid();
 get diagnostics n=row_count; return n;
end $function$;

CREATE OR REPLACE FUNCTION public.vd_set_call_day(p_day date, p_windows jsonb, p_duration integer, p_restore boolean, p_expected_revision bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rev bigint;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager') then raise exception 'Owner or manager access required';end if;
 if p_day is null or p_day<(now() at time zone 'America/New_York')::date or p_day>(now() at time zone 'America/New_York')::date+90 then raise exception 'Choose a date within the next 90 days';end if;
 if p_restore is null then raise exception 'Invalid day action';end if;
 if not p_restore then
  if p_duration is not null and (p_duration not between 15 and 120 or p_duration%15<>0) then raise exception 'Invalid appointment duration';end if;
  perform vd_private.validate_call_windows(p_windows);
 end if;
 perform pg_advisory_xact_lock(721604230);
 update public.vd_call_availability set revision=revision+1,updated_at=now() where id=1 and revision=p_expected_revision returning revision into rev;
 if rev is null then raise exception 'Availability changed in another session. Refresh and try again';end if;
 if p_restore then delete from public.vd_call_day_overrides where day=p_day;
 else
  insert into public.vd_call_day_overrides(day,windows,duration_minutes) values(p_day,p_windows,p_duration) on conflict(day) do update set windows=excluded.windows,duration_minutes=excluded.duration_minutes,updated_at=now();
  -- Replacing a date is explicit: remove only unsold manual slots on that date as well.
  delete from public.vd_call_slots where status='open' and source='manual' and (starts_at at time zone 'America/New_York')::date=p_day;
 end if;
 perform vd_private.refresh_call_slots();
 return rev;
end $function$;
COMMIT;
