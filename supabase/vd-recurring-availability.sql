-- Recurring availability: quarter-hour local times, opt-in publication, date exceptions.
-- All scheduling is Eastern time; a rolling 90-day horizon is regenerated without
-- changing confirmed, cancelled, or completed appointments.
alter table public.vd_call_slots add column source text not null default 'manual' check(source in ('manual','recurring'));
create index vd_call_slots_starts_status on public.vd_call_slots(starts_at,status);
create table public.vd_call_availability(
 id int primary key check(id=1),
 duration_minutes int not null default 30 check(duration_minutes between 15 and 120 and duration_minutes%15=0),
 weekly jsonb not null default '{"0":[],"1":[],"2":[],"3":[],"4":[],"5":[],"6":[]}',
 revision bigint not null default 1,
 updated_at timestamptz not null default now()
);
insert into public.vd_call_availability(id) values(1);
create table public.vd_call_day_overrides(
 day date primary key,
 windows jsonb not null,
 duration_minutes int check(duration_minutes between 15 and 120 and duration_minutes%15=0),
 updated_at timestamptz not null default now()
);
alter table public.vd_call_availability enable row level security;
alter table public.vd_call_day_overrides enable row level security;
revoke all on public.vd_call_availability,public.vd_call_day_overrides from public,anon,authenticated;
grant select on public.vd_call_availability,public.vd_call_day_overrides to authenticated;
grant all on public.vd_call_availability,public.vd_call_day_overrides to service_role;
create policy vd_call_availability_staff on public.vd_call_availability for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));
create policy vd_call_overrides_staff on public.vd_call_day_overrides for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));

-- Google Calendar's busy-only cache never exposes other event names or guest data.
create table public.vd_calendar_state(
 id int primary key check(id=1), connected boolean not null default false,
 account_email text, last_synced_at timestamptz, status text not null default 'not_connected',
 updated_at timestamptz not null default now()
);
insert into public.vd_calendar_state(id) values(1);
create table public.vd_calendar_busy(
 starts_at timestamptz not null, ends_at timestamptz not null,
 primary key(starts_at,ends_at), check(ends_at>starts_at)
);
create index vd_calendar_busy_range on public.vd_calendar_busy using gist(tstzrange(starts_at,ends_at,'[)'));
alter table public.vd_calendar_state enable row level security;
alter table public.vd_calendar_busy enable row level security;
revoke all on public.vd_calendar_state,public.vd_calendar_busy from public,anon,authenticated;
grant select on public.vd_calendar_state to authenticated;
grant all on public.vd_calendar_state,public.vd_calendar_busy to service_role;
create policy vd_calendar_state_staff on public.vd_calendar_state for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));

create function vd_private.call_slot_free(p_start timestamptz,p_end timestamptz) returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce((select not connected or (status='connected' and last_synced_at>now()-interval '6 minutes'
 and not exists(select 1 from public.vd_calendar_busy b where tstzrange(b.starts_at,b.ends_at,'[)') && tstzrange(p_start,p_end,'[)'))) from public.vd_calendar_state where id=1),false)
$$;
revoke all on function vd_private.call_slot_free(timestamptz,timestamptz) from public;
grant execute on function vd_private.call_slot_free(timestamptz,timestamptz) to anon,authenticated,service_role;
alter policy vd_call_public on public.vd_call_slots using(status='open' and starts_at>now()+interval '15 minutes' and starts_at<now()+interval '90 days' and vd_private.call_slot_free(starts_at,ends_at));

create function vd_private.validate_call_windows(p_windows jsonb) returns void
language plpgsql immutable set search_path='' as $$
declare entry jsonb; a int; b int; prev_end int:=-1;
begin
 if p_windows is null or jsonb_typeof(p_windows)<>'array' or jsonb_array_length(p_windows)>8 then raise exception 'Use up to eight availability blocks per day';end if;
 for entry in select value from jsonb_array_elements(p_windows) order by (value->>'start')::int loop
  if jsonb_typeof(entry)<>'object' or not (entry ? 'start' and entry ? 'end') or jsonb_typeof(entry->'start')<>'number' or jsonb_typeof(entry->'end')<>'number' or (entry->>'start')!~'^\d+$' or (entry->>'end')!~'^\d+$' then raise exception 'Invalid availability block';end if;
  a:=(entry->>'start')::int;b:=(entry->>'end')::int;
  if a<0 or a>1425 or b>1440 or b<=a or a%15<>0 or b%15<>0 or prev_end>a then raise exception 'Availability must use nonoverlapping quarter-hour times';end if;
  prev_end:=b;
 end loop;
end $$;
revoke all on function vd_private.validate_call_windows(jsonb) from public,anon,authenticated;

create function vd_private.desired_call_slots() returns table(starts_at timestamptz,ends_at timestamptz)
language sql stable set search_path='' as $$
 with days as (select ((now() at time zone 'America/New_York')::date+g) as local_day from generate_series(0,90) g),
 rules as (select d.local_day as local_day,coalesce(o.windows,a.weekly->(extract(dow from d.local_day)::int::text),'[]'::jsonb) blocks,coalesce(o.duration_minutes,a.duration_minutes) mins
 from days d cross join public.vd_call_availability a left join public.vd_call_day_overrides o on o.day=d.local_day where a.id=1),
 wall as (select r.local_day::timestamp+make_interval(mins=>m) s,r.local_day::timestamp+make_interval(mins=>m+r.mins) e,r.mins
 from rules r cross join lateral jsonb_array_elements(r.blocks) b cross join lateral generate_series((b->>'start')::int,(b->>'end')::int-r.mins,r.mins) m),
 instants as (select s at time zone 'America/New_York' st,e at time zone 'America/New_York' en,s,e,mins from wall)
 select st,en from instants where st>now()+interval '15 minutes' and st<now()+interval '90 days'
 and (st at time zone 'America/New_York')=s and (en at time zone 'America/New_York')=e and en-st=make_interval(mins=>mins)
$$;
revoke all on function vd_private.desired_call_slots() from public,anon,authenticated;

create function vd_private.refresh_call_slots() returns integer
language plpgsql security definer set search_path='' as $$
declare cnt integer;
begin
 perform pg_advisory_xact_lock(721604230);
 -- Preserve booked/completed/cancelled records and independently published manual slots.
 delete from public.vd_call_slots s where source='recurring' and status='open' and
  (s.starts_at<=now()+interval '15 minutes' or not exists(select 1 from vd_private.desired_call_slots() d where d.starts_at=s.starts_at and d.ends_at=s.ends_at));
 insert into public.vd_call_slots(starts_at,ends_at,source)
 select d.starts_at,d.ends_at,'recurring' from vd_private.desired_call_slots() d
 where not exists(select 1 from public.vd_call_slots s where
    ((s.status in ('open','booked','completed') and tstzrange(s.starts_at,s.ends_at,'[)') && tstzrange(d.starts_at,d.ends_at,'[)'))
     or (s.status='cancelled' and s.inquiry_id is null and s.starts_at=d.starts_at and s.ends_at=d.ends_at)))
 on conflict do nothing;
 get diagnostics cnt=row_count;
 return cnt;
end $$;
revoke all on function vd_private.refresh_call_slots() from public,anon,authenticated;
grant execute on function vd_private.refresh_call_slots() to service_role;

create function public.vd_save_call_availability(p_weekly jsonb,p_duration int,p_expected_revision bigint) returns bigint
language plpgsql security definer set search_path='' as $$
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
end $$;
revoke all on function public.vd_save_call_availability(jsonb,int,bigint) from public,anon;
grant execute on function public.vd_save_call_availability(jsonb,int,bigint) to authenticated;

create function public.vd_set_call_day(p_day date,p_windows jsonb,p_duration int,p_restore boolean,p_expected_revision bigint) returns bigint
language plpgsql security definer set search_path='' as $$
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
end $$;
revoke all on function public.vd_set_call_day(date,jsonb,int,boolean,bigint) from public,anon;
grant execute on function public.vd_set_call_day(date,jsonb,int,boolean,bigint) to authenticated;

create function public.vd_call_open_summary() returns table(day date,open_count bigint)
language sql stable security invoker set search_path='' as $$
 select (s.starts_at at time zone 'America/New_York')::date,count(*) from public.vd_call_slots s
 where s.status='open' and s.starts_at>now()+interval '15 minutes' and s.starts_at<now()+interval '90 days'
 and vd_private.call_slot_free(s.starts_at,s.ends_at)
 group by 1 order by 1
$$;
revoke all on function public.vd_call_open_summary() from public,anon;
grant execute on function public.vd_call_open_summary() to authenticated;

-- Lock mutations against schedule changes. Booking continues using the same
-- contact/slot transaction, with the busy calendar checked inside the lock.
create or replace function public.vd_book_call(p_slot uuid,p_name text,p_email text,p_phone text,p_interest text) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare s public.vd_call_slots; i uuid; email_normal text:=lower(trim(p_email)); phone_normal text:=regexp_replace(p_phone,'[^0-9]','','g');
begin
 if p_slot is null or p_name is null or p_email is null or p_phone is null or length(trim(p_name)) not between 1 and 120 or length(email_normal)>254 or email_normal !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or length(phone_normal) not between 10 and 15 or p_phone !~ '^[+]?[0-9 ().-]{7,25}$' or length(coalesce(p_interest,''))>160 then raise exception 'Invalid contact details'; end if;
 perform pg_advisory_xact_lock_shared(721604230);
 perform pg_advisory_xact_lock(hashtextextended(email_normal,17));
 perform pg_advisory_xact_lock(hashtextextended(phone_normal,18));
 select * into s from public.vd_call_slots where id=p_slot for update;
 if not found or s.status<>'open' or s.starts_at<=now()+interval '15 minutes' or s.starts_at>now()+interval '90 days' or not vd_private.call_slot_free(s.starts_at,s.ends_at) then raise exception 'This appointment is no longer available'; end if;
 if exists(select 1 from public.vd_call_slots c join public.vd_inquiries q on q.id=c.inquiry_id where c.status='booked' and c.starts_at>now() and (lower(q.email)=email_normal or regexp_replace(q.phone,'[^0-9]','','g')=phone_normal)) then raise exception 'An appointment is already booked for these contact details'; end if;
 insert into public.vd_inquiries(name,email,phone,package_interest,source,is_callback,status,follow_up)
 values(trim(p_name),email_normal,trim(p_phone),coalesce(trim(p_interest),''),'Website',false,'New',(s.starts_at at time zone 'America/New_York')::date) returning id into i;
 update public.vd_call_slots set status='booked',inquiry_id=i where id=p_slot returning * into s;
 perform vd_private.call_notice(s,email_normal,'call-confirmation',now());
 if s.starts_at>now()+interval '2 hours' then perform vd_private.call_notice(s,email_normal,'call-reminder',s.starts_at-interval '1 hour'); end if;
 return jsonb_build_object('id',s.id,'starts_at',s.starts_at,'ends_at',s.ends_at);
end $$;
-- Existing booking RPC ACL is preserved by CREATE OR REPLACE. The publicly callable Edge Function continues to invoke it as service_role; anon/authenticated already have no direct EXECUTE privilege.

-- Reuse existing staff mutation logic with lock and exact quarter-hour rules.
create or replace function public.vd_manage_call_slot(p_action text,p_id uuid default null,p_start timestamptz default null,p_end timestamptz default null) returns uuid
language plpgsql security definer set search_path='' as $$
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
end $$;
-- Existing staff RPC ACL is preserved by CREATE OR REPLACE.


select cron.schedule('vd-refresh-call-availability','17 7 * * *','select vd_private.refresh_call_slots()');
