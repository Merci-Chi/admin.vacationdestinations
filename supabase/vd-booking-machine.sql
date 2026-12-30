-- Phone appointments are separate from resort reservations and payment.
create table public.vd_call_slots (
 id uuid primary key default gen_random_uuid(),
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 status text not null default 'open' check(status in ('open','booked','completed','cancelled')),
 inquiry_id uuid unique references public.vd_inquiries(id),
 created_at timestamptz not null default now(),
 check(ends_at>starts_at and ends_at<=starts_at+interval '2 hours'),
 check(status<>'booked' or inquiry_id is not null),
 exclude using gist (tstzrange(starts_at,ends_at,'[)') with &&) where (status in ('open','booked'))
);
alter table public.vd_call_slots enable row level security;
revoke all on public.vd_call_slots from anon,authenticated;
grant select(id,starts_at,ends_at) on public.vd_call_slots to anon;
grant select on public.vd_call_slots to authenticated;
grant all on public.vd_call_slots to service_role;
create policy vd_call_public on public.vd_call_slots for select to anon using(status='open' and starts_at>now()+interval '15 minutes' and starts_at<now()+interval '90 days');
create policy vd_call_staff on public.vd_call_slots for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));

create function vd_private.call_notice(p_slot public.vd_call_slots,p_email text,p_kind text,p_due timestamptz) returns void
language plpgsql security definer set search_path='' as $$
declare stamp text:=to_char(p_slot.starts_at at time zone 'America/New_York','FMDay, FMMonth FMDD, YYYY "at" FMHH12:MI AM')||' Eastern time'; title text; msg text;
begin
 if p_kind='call-confirmation' then title:='Your Vacation Destinations call is booked'; msg:='Your phone appointment is confirmed for '||stamp||'. Jennifer or our team will call the phone number you provided. This is a consultation, not a confirmed resort reservation.';
 elsif p_kind='call-reminder' then title:='Reminder: your Vacation Destinations call'; msg:='Your scheduled phone call is on '||stamp||'. We look forward to helping with your vacation. This is not a confirmed resort reservation.';
 elsif p_kind='call-cancelled' then title:='Your Vacation Destinations call was cancelled'; msg:='Your phone appointment for '||stamp||' was cancelled. Please visit Book Now to choose another available time or call (863) 345-0578.';
 else raise exception 'Unsupported call notice'; end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(p_slot.inquiry_id::text,p_kind,p_email,title,msg,p_due,p_slot.id::text||':'||p_kind) on conflict(dedupe_key) do nothing;
end $$;
revoke all on function vd_private.call_notice(public.vd_call_slots,text,text,timestamptz) from public,anon,authenticated;

-- Only the public booking edge function uses this RPC. A row lock and the
-- exclusion constraint serialize competing bookings and prevent overlap.
create function public.vd_book_call(p_slot uuid,p_name text,p_email text,p_phone text,p_interest text) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare s public.vd_call_slots; i uuid; email_normal text:=lower(trim(p_email)); phone_normal text:=regexp_replace(p_phone,'[^0-9]','','g');
begin
 if p_slot is null or p_name is null or p_email is null or p_phone is null or length(trim(p_name)) not between 1 and 120 or length(email_normal)>254 or email_normal !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or length(phone_normal) not between 10 and 15 or p_phone !~ '^[+]?[0-9 ().-]{7,25}$' or length(coalesce(p_interest,''))>160 then raise exception 'Invalid contact details'; end if;
 perform pg_advisory_xact_lock(hashtextextended(email_normal,17));
 perform pg_advisory_xact_lock(hashtextextended(phone_normal,18));
 select * into s from public.vd_call_slots where id=p_slot for update;
 if not found or s.status<>'open' or s.starts_at<=now()+interval '15 minutes' or s.starts_at>now()+interval '90 days' then raise exception 'This appointment is no longer available'; end if;
 if exists(select 1 from public.vd_call_slots c join public.vd_inquiries q on q.id=c.inquiry_id where c.status='booked' and c.starts_at>now() and (lower(q.email)=email_normal or regexp_replace(q.phone,'[^0-9]','','g')=phone_normal)) then raise exception 'An appointment is already booked for these contact details'; end if;
 insert into public.vd_inquiries(name,email,phone,package_interest,source,is_callback,status,follow_up)
 values(trim(p_name),email_normal,trim(p_phone),coalesce(trim(p_interest),''),'Website',false,'New',(s.starts_at at time zone 'America/New_York')::date) returning id into i;
 update public.vd_call_slots set status='booked',inquiry_id=i where id=p_slot returning * into s;
 perform vd_private.call_notice(s,email_normal,'call-confirmation',now());
 if s.starts_at>now()+interval '2 hours' then perform vd_private.call_notice(s,email_normal,'call-reminder',s.starts_at-interval '1 hour'); end if;
 return jsonb_build_object('id',s.id,'starts_at',s.starts_at,'ends_at',s.ends_at);
end $$;
revoke all on function public.vd_book_call(uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.vd_book_call(uuid,text,text,text,text) to service_role;
grant usage on schema vd_private to service_role;
grant execute on function vd_private.call_notice(public.vd_call_slots,text,text,timestamptz) to service_role;

create function public.vd_manage_call_slot(p_action text,p_id uuid default null,p_start timestamptz default null,p_end timestamptz default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare s public.vd_call_slots; email_addr text;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent') then raise exception 'Staff access required'; end if;
 if p_action='create' then
  if public.vd_staff_role() not in ('owner','manager') or p_start is null or p_end is null or p_start<=now()+interval '15 minutes' or p_start>=now()+interval '90 days' or p_end<=p_start or p_end>p_start+interval '2 hours' then raise exception 'Publish a future slot (up to 90 days ahead and 2 hours long)'; end if;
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
end $$;
revoke all on function public.vd_manage_call_slot(text,uuid,timestamptz,timestamptz) from public,anon;
grant execute on function public.vd_manage_call_slot(text,uuid,timestamptz,timestamptz) to authenticated;

-- Push subscription and delivery records are private; the worker only sends generic alerts.
create table public.vd_push_keys(id int primary key check(id=1), public_key text not null, private_key text not null);
create table public.vd_push_subscriptions(
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 endpoint text not null unique check(length(endpoint)<=2048 and endpoint like 'https://%'), p256dh text not null check(length(p256dh) between 80 and 100),
 auth_key text not null check(length(auth_key) between 20 and 40), created_at timestamptz not null default now()
);
create table public.vd_push_jobs(
 id uuid primary key default gen_random_uuid(), subscription_id uuid not null references public.vd_push_subscriptions(id) on delete cascade,
 title text not null, body text not null, route text not null, created_at timestamptz not null default now(),
 status text not null default 'queued' check(status in ('queued','sending','sent','failed')), attempts int not null default 0, lease_until timestamptz
);
create index vd_push_jobs_due on public.vd_push_jobs(status,created_at);
alter table public.vd_push_keys enable row level security;
alter table public.vd_push_subscriptions enable row level security;
alter table public.vd_push_jobs enable row level security;
revoke all on public.vd_push_keys,public.vd_push_subscriptions,public.vd_push_jobs from anon,authenticated;
grant all on public.vd_push_keys,public.vd_push_subscriptions,public.vd_push_jobs to service_role;
grant select,delete on public.vd_push_subscriptions to authenticated;
grant insert(endpoint,p256dh,auth_key) on public.vd_push_subscriptions to authenticated;
create policy vd_push_own on public.vd_push_subscriptions for all to authenticated using (user_id=(select auth.uid()) and (select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer')) with check (user_id=(select auth.uid()) and (select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));
create function public.vd_push_public_key() returns text language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or coalesce(public.vd_staff_role(),'') not in ('owner','manager','agent','viewer') then raise exception 'Staff access required'; end if;
 return (select public_key from public.vd_push_keys where id=1);
end $$;
revoke all on function public.vd_push_public_key() from public,anon;
grant execute on function public.vd_push_public_key() to authenticated;

create function vd_private.push_event(p_title text,p_body text,p_route text) returns void language sql security definer set search_path='' as $$
 insert into public.vd_push_jobs(subscription_id,title,body,route)
 select s.id,p_title,p_body,p_route from public.vd_push_subscriptions s join public.vd_staff a on a.user_id=s.user_id where a.active and not a.setup_required;
$$;
revoke all on function vd_private.push_event(text,text,text) from public,anon,authenticated;
create function vd_private.push_new_record() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='vd_call_slots' then
  if new.status='booked' and old.status='open' then perform vd_private.push_event('New scheduled call','A guest booked a phone appointment.','appointments'); end if;
 elsif tg_table_name='vd_inquiries' then
  if new.source='Website' and new.is_callback then perform vd_private.push_event('New website inquiry','A guest is waiting for your follow-up.','inquiries'); end if;
 elsif new.kind='reservation' then
  if tg_op='INSERT' then perform vd_private.push_event('New reservation','A reservation is ready for review.','reservations');
  elsif coalesce((new.body->>'paid')::numeric,0)>coalesce((old.body->>'paid')::numeric,0) then perform vd_private.push_event('Payment received','Open Reservations to review the payment.','reservations'); end if;
 end if;
 return new;
end $$;
revoke all on function vd_private.push_new_record() from public,anon,authenticated;
create trigger vd_push_reservation after insert or update on public.vd_admin_records for each row execute function vd_private.push_new_record();
create trigger vd_push_appointment after update on public.vd_call_slots for each row execute function vd_private.push_new_record();
create trigger vd_push_inquiry after insert on public.vd_inquiries for each row execute function vd_private.push_new_record();

create function public.vd_claim_push_jobs() returns setof public.vd_push_jobs language sql security invoker set search_path='' as $$
 update public.vd_push_jobs set status='sending',attempts=attempts+1,lease_until=now()+interval '3 minutes'
 where id in (select id from public.vd_push_jobs where (status='queued' or (status='sending' and lease_until<now())) and attempts<3 and created_at>now()-interval '24 hours' order by created_at for update skip locked limit 30) returning *;
$$;
revoke all on function public.vd_claim_push_jobs() from public,anon,authenticated;
grant execute on function public.vd_claim_push_jobs() to service_role;
