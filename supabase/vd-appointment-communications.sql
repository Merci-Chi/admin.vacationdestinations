-- Staff can compose a message to the verified inquiry contact, not an arbitrary address.
create function public.vd_queue_call_message(p_inquiry uuid,p_subject text,p_body text,p_request_id uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare email_addr text; jid uuid;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent') then raise exception 'Staff access required'; end if;
 if p_request_id is null or length(trim(coalesce(p_subject,''))) not between 1 and 250 or length(trim(coalesce(p_body,''))) not between 1 and 30000 then raise exception 'Subject and message required'; end if;
 select q.email into email_addr from public.vd_inquiries q join public.vd_call_slots s on s.inquiry_id=q.id where q.id=p_inquiry;
 if email_addr is null or email_addr='' then raise exception 'Appointment email address unavailable'; end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,dedupe_key)
 values(p_inquiry::text,'call-manual',email_addr,trim(p_subject),trim(p_body),p_inquiry::text||':call-manual:'||p_request_id::text) on conflict(dedupe_key) do nothing returning id into jid;
 return jid;
end $$;
revoke all on function public.vd_queue_call_message(uuid,text,text,uuid) from public,anon;
grant execute on function public.vd_queue_call_message(uuid,text,text,uuid) to authenticated;
create function public.vd_cancel_call_email(p_job_id uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent') then raise exception 'Staff access required'; end if;
 update public.vd_email_jobs set status='cancelled' where id=p_job_id and template_id like 'call-%' and status='queued' and attempts=0 and lease_until is null and provider_id is null;
 if not found then raise exception 'This message can no longer be cancelled'; end if;
end $$;
revoke all on function public.vd_cancel_call_email(uuid) from public,anon;
grant execute on function public.vd_cancel_call_email(uuid) to authenticated;
create function public.vd_send_test_push() returns integer language plpgsql security definer set search_path='' as $$
declare n integer;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent','viewer') then raise exception 'Staff access required'; end if;
 if exists(select 1 from public.vd_push_jobs j join public.vd_push_subscriptions s on s.id=j.subscription_id where s.user_id=auth.uid() and j.title='Test notification' and j.created_at>now()-interval '1 minute') then raise exception 'Wait a minute before sending another test'; end if;
 insert into public.vd_push_jobs(subscription_id,title,body,route)
 select id,'Test notification','Your Vacation Destinations notifications are working.','dashboard' from public.vd_push_subscriptions where user_id=auth.uid();
 get diagnostics n=row_count; return n;
end $$;
revoke all on function public.vd_send_test_push() from public,anon;
grant execute on function public.vd_send_test_push() to authenticated;
