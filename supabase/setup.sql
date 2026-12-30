-- Run in a dedicated Vacation Destinations project after reviewing this file.
-- Creates an independent admin schema; never replaces existing checkout tables.
begin;
create schema if not exists vd_private;
revoke all on schema vd_private from public;
grant usage on schema vd_private to authenticated, service_role;

create table if not exists public.vd_staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name text not null,
  role text not null check (role in ('owner','manager','agent','viewer')),
  active boolean not null default true
);
alter table public.vd_staff enable row level security;
revoke all on public.vd_staff from anon, authenticated;
grant select on public.vd_staff to authenticated;
drop policy if exists vd_staff_self on public.vd_staff;
create policy vd_staff_self on public.vd_staff for select to authenticated using (user_id=(select auth.uid()) and active);

create or replace function public.vd_staff_role()
returns text language sql stable security invoker set search_path='' as $$
  select role from public.vd_staff where user_id=auth.uid() and active
$$;
revoke all on function public.vd_staff_role() from public, anon;
grant execute on function public.vd_staff_role() to authenticated,service_role;

create table if not exists public.vd_admin_records (
  kind text not null check(kind in ('reservation','package','policy','template','rule','document','setting')),
  record_id text not null check(length(record_id) between 1 and 250),
  body jsonb not null check(jsonb_typeof(body)='object'),
  updated_at timestamptz not null default now(),
  primary key(kind,record_id)
);
alter table public.vd_admin_records enable row level security;
revoke all on public.vd_admin_records from anon, authenticated;
grant select,insert,update on public.vd_admin_records to authenticated;
drop policy if exists vd_records_read on public.vd_admin_records;
create policy vd_records_read on public.vd_admin_records for select to authenticated using (
  (select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer')
);
drop policy if exists vd_records_insert on public.vd_admin_records;
create policy vd_records_insert on public.vd_admin_records for insert to authenticated with check (
  (select auth.jwt()->>'aal') in ('aal1','aal2') and ((select public.vd_staff_role()) in ('owner','manager') or
  (kind='reservation' and (select public.vd_staff_role())='agent'))
);
drop policy if exists vd_records_update on public.vd_admin_records;
create policy vd_records_update on public.vd_admin_records for update to authenticated
using ((select auth.jwt()->>'aal') in ('aal1','aal2') and ((select public.vd_staff_role()) in ('owner','manager') or (kind='reservation' and (select public.vd_staff_role())='agent')))
with check ((select auth.jwt()->>'aal') in ('aal1','aal2') and ((select public.vd_staff_role()) in ('owner','manager') or (kind='reservation' and (select public.vd_staff_role())='agent')));

create table if not exists public.vd_public_packages (
  id text primary key,
  title text not null,
  price numeric not null check(price>=0),
  fees numeric not null default 0 check(fees>=0),
  stay text not null,
  variant text,
  description text,
  image text,
  detail text,
  timezone text,
  updated_at timestamptz not null default now()
);
create table if not exists public.vd_public_policies (
  id text primary key,
  title text not null,
  version integer not null check(version>0),
  content text not null,
  scope text not null,
  required boolean not null,
  published_at timestamptz not null default now()
);
create table if not exists public.vd_policy_versions (
  policy_id text not null,
  version integer not null check(version>0),
  title text not null,
  content text not null,
  scope text not null,
  required boolean not null,
  published_at timestamptz not null default now(),
  primary key(policy_id,version)
);
create table if not exists public.vd_policy_acceptances (
  id uuid primary key default gen_random_uuid(),
  reservation_id text not null,
  policy_id text not null,
  version integer not null,
  accepted_at timestamptz not null default now(),
  method text not null,
  evidence_reference text not null default '',
  foreign key(policy_id,version) references public.vd_policy_versions(policy_id,version),
  unique(reservation_id,policy_id,version)
);
create table if not exists public.vd_audit_log (
  id bigint generated always as identity primary key,
  kind text not null,
  record_id text not null,
  actor uuid,
  action text not null,
  at timestamptz not null default now()
);
alter table public.vd_public_packages enable row level security;
alter table public.vd_public_policies enable row level security;
alter table public.vd_policy_versions enable row level security;
alter table public.vd_policy_acceptances enable row level security;
alter table public.vd_audit_log enable row level security;
revoke all on public.vd_public_packages,public.vd_public_policies,public.vd_policy_versions,public.vd_policy_acceptances,public.vd_audit_log from anon,authenticated;
grant select on public.vd_public_packages,public.vd_public_policies to anon,authenticated;
grant select on public.vd_policy_versions,public.vd_policy_acceptances,public.vd_audit_log to authenticated;
drop policy if exists vd_public_packages_read on public.vd_public_packages;
create policy vd_public_packages_read on public.vd_public_packages for select to anon,authenticated using(true);
drop policy if exists vd_public_policies_read on public.vd_public_policies;
create policy vd_public_policies_read on public.vd_public_policies for select to anon,authenticated using(true);
drop policy if exists vd_versions_staff on public.vd_policy_versions;
create policy vd_versions_staff on public.vd_policy_versions for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) is not null);
drop policy if exists vd_acceptances_staff on public.vd_policy_acceptances;
create policy vd_acceptances_staff on public.vd_policy_acceptances for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) is not null);
drop policy if exists vd_audit_staff on public.vd_audit_log;
create policy vd_audit_staff on public.vd_audit_log for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager'));

create table if not exists public.vd_email_jobs (
  id uuid primary key default gen_random_uuid(),
  reservation_id text not null,
  template_id text not null,
  recipient text not null,
  subject text not null,
  body text not null,
  status text not null default 'queued' check(status in ('queued','sending','sent','failed','cancelled')),
  due_at timestamptz not null default now(),
  attempts integer not null default 0,
  lease_until timestamptz,
  provider_id text,
  last_error text,
  dedupe_key text unique not null,
  created_at timestamptz not null default now()
);
create index if not exists vd_email_due on public.vd_email_jobs(status,due_at);
alter table public.vd_email_jobs enable row level security;
revoke all on public.vd_email_jobs from anon,authenticated;
grant select on public.vd_email_jobs to authenticated;
drop policy if exists vd_email_read on public.vd_email_jobs;
create policy vd_email_read on public.vd_email_jobs for select to authenticated using (
 (select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer')
);

-- Protect state changes independently of frontend controls.
create or replace function vd_private.validate_record()
returns trigger language plpgsql security invoker set search_path='' as $$
declare b jsonb:=new.body; oldb jsonb; existing_price numeric; existing_paid numeric;
begin
 if tg_op='UPDATE' then oldb:=old.body; end if;
 if b->>'id' is distinct from new.record_id then raise exception 'Record ID mismatch'; end if;
 new.updated_at:=now();
 if new.kind='reservation' then
  if coalesce(b->>'name','')='' or coalesce(b->>'email','') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Guest name and valid email required'; end if;
  if coalesce((b->>'price')::numeric,-1)<0 or coalesce((b->>'fees')::numeric,-1)<0 or coalesce((b->>'paid')::numeric,-1)<0 then raise exception 'Invalid payment amounts'; end if;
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
end $$;
revoke all on function vd_private.validate_record() from public,anon,authenticated;
drop trigger if exists vd_validate on public.vd_admin_records;
create trigger vd_validate before insert or update on public.vd_admin_records for each row execute function vd_private.validate_record();

-- A private trigger maintains public-only snapshots and an append-only policy history.
create or replace function vd_private.publish_record()
returns trigger language plpgsql security definer set search_path='' as $$
declare b jsonb:=new.body;
begin
 insert into public.vd_audit_log(kind,record_id,actor,action) values(new.kind,new.record_id,auth.uid(),tg_op);
 if new.kind='package' then
  if coalesce((b->>'published')::boolean,false) then
   insert into public.vd_public_packages(id,title,price,fees,stay,variant,description,image,detail,timezone)
   values(new.record_id,b->>'title',(b->>'price')::numeric,(b->>'fees')::numeric,coalesce(b->>'stay',''),b->>'variant',b->>'description',b->>'image',b->>'detail',b->>'timezone')
   on conflict(id) do update set title=excluded.title,price=excluded.price,fees=excluded.fees,stay=excluded.stay,variant=excluded.variant,description=excluded.description,image=excluded.image,detail=excluded.detail,timezone=excluded.timezone,updated_at=now();
  else delete from public.vd_public_packages where id=new.record_id; end if;
 elsif new.kind='policy' then
  if coalesce((b->>'published')::boolean,false) then
   insert into public.vd_policy_versions(policy_id,version,title,content,scope,required)
   values(new.record_id,(b->>'version')::integer,b->>'title',b->>'content',coalesce(b->>'scope','All destinations'),coalesce((b->>'required')::boolean,false))
   on conflict(policy_id,version) do nothing;
   if not exists(select 1 from public.vd_policy_versions v where v.policy_id=new.record_id and v.version=(b->>'version')::integer and v.content=b->>'content' and v.title=b->>'title' and v.scope=coalesce(b->>'scope','All destinations') and v.required=coalesce((b->>'required')::boolean,false)) then raise exception 'Published policy versions are immutable'; end if;
   insert into public.vd_public_policies(id,title,version,content,scope,required)
   values(new.record_id,b->>'title',(b->>'version')::integer,b->>'content',coalesce(b->>'scope','All destinations'),coalesce((b->>'required')::boolean,false))
   on conflict(id) do update set title=excluded.title,version=excluded.version,content=excluded.content,scope=excluded.scope,required=excluded.required,published_at=case when vd_public_policies.version<>excluded.version then now() else vd_public_policies.published_at end;
  else delete from public.vd_public_policies where id=new.record_id; end if;
 end if;
 return new;
end $$;
revoke all on function vd_private.publish_record() from public,anon,authenticated;
drop trigger if exists vd_publish on public.vd_admin_records;
create trigger vd_publish after insert or update on public.vd_admin_records for each row execute function vd_private.publish_record();

create or replace function vd_private.render_text(t text,r jsonb)
returns text language plpgsql immutable set search_path='' as $$
declare result text:=coalesce(t,'');
begin
 result:=replace(result,'{{first_name}}',split_part(coalesce(r->>'name','Guest'),' ',1));
 result:=replace(result,'{{destination}}',coalesce(r->>'destination',''));
 result:=replace(result,'{{reference}}',coalesce(r->>'reference',''));
 result:=replace(result,'{{requested_dates}}',coalesce(nullif(r->>'requested',''),'Undecided'));
 result:=replace(result,'{{checkin}}',coalesce(nullif(r->>'checkin',''),'Pending'));
 result:=replace(result,'{{checkout}}',coalesce(nullif(r->>'checkout',''),'Pending'));
 result:=replace(result,'{{resort_confirmation}}',coalesce(nullif(r->>'resortConfirmation',''),'Pending'));
 result:=replace(result,'{{balance}}','$'||greatest(0,coalesce((r->>'price')::numeric,0)+coalesce((r->>'fees')::numeric,0)-coalesce((r->>'paid')::numeric,0))::text);
 result:=replace(result,'{{paid}}','$'||coalesce(r->>'paid','0'));
 result:=replace(result,'{{instructions}}',coalesce(nullif(r->>'instructions',''),'Contact reservations for instructions.'));
 if result ~ '\{\{[a-z_]+\}\}' then raise exception 'Unknown email personalization field'; end if;
 return result;
end $$;
revoke all on function vd_private.render_text(text,jsonb) from public,anon,authenticated;
create or replace function vd_private.enqueue(r jsonb,t_id text,due timestamptz,key text)
returns void language plpgsql security definer set search_path='' as $$
declare t jsonb; message text; subj text; category text;
begin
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
end $$;
revoke all on function vd_private.enqueue(jsonb,text,timestamptz,text) from public,anon,authenticated;

create or replace function vd_private.schedule_reservation()
returns trigger language plpgsql security definer set search_path='' as $$
declare r jsonb:=new.body; oldr jsonb; rule record; due timestamptz; tz text; dest_date date; schedule_key text;
begin
 if new.kind<>'reservation' then return new; end if;
 if tg_op='UPDATE' then oldr:=old.body; end if;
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
end $$;
revoke all on function vd_private.schedule_reservation() from public,anon,authenticated;
drop trigger if exists vd_schedule on public.vd_admin_records;
create trigger vd_schedule after insert or update on public.vd_admin_records for each row execute function vd_private.schedule_reservation();

create or replace function vd_private.manual_email(p_reservation text,p_template text)
returns void language plpgsql security definer set search_path='' as $$
declare r jsonb;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation;
 if r is null then raise exception 'Reservation not found'; end if;
 if exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id=p_template and created_at>now()-interval '1 minute' and status <> 'cancelled') then raise exception 'A matching email was recently queued'; end if;
 perform vd_private.enqueue(r,p_template,now(),p_reservation||':'||p_template||':manual:'||gen_random_uuid()::text);
end $$;
revoke all on function vd_private.manual_email(text,text) from public,anon;
grant execute on function vd_private.manual_email(text,text) to authenticated;
create or replace function public.vd_queue_manual_email(p_reservation text,p_template text)
returns void language sql security invoker set search_path='' as $$select vd_private.manual_email(p_reservation,p_template)$$;
revoke all on function public.vd_queue_manual_email(text,text) from public,anon;
grant execute on function public.vd_queue_manual_email(text,text) to authenticated;

-- Record evidence of actual offline acceptance; never infer it from a submitted request.
create or replace function vd_private.record_terms(p_reservation text,p_evidence text,p_method text,p_versions jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare r jsonb; terms record; base_version integer;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2') or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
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
end $$;
revoke all on function vd_private.record_terms(text,text,text,jsonb) from public,anon;
grant execute on function vd_private.record_terms(text,text,text,jsonb) to authenticated;
create or replace function public.vd_record_terms(p_reservation text,p_evidence text,p_method text,p_versions jsonb)
returns void language sql security invoker set search_path='' as $$select vd_private.record_terms(p_reservation,p_evidence,p_method,p_versions)$$;
revoke all on function public.vd_record_terms(text,text,text,jsonb) from public,anon;
grant execute on function public.vd_record_terms(text,text,text,jsonb) to authenticated;

-- A changed reminder rule affects pending jobs only, never already delivered messages.
create or replace function vd_private.reschedule_rule()
returns trigger language plpgsql security definer set search_path='' as $$
declare r record; due timestamptz; tz text; event text:=new.body->>'event';
begin
 if new.kind<>'rule' or new.body=old.body then return new; end if;
 if new.record_id not in ('reminder-30','reminder-14','welcome','checkin','checkout','thanks','review') then return new; end if;
 update public.vd_email_jobs set status='cancelled' where status='queued' and template_id=new.record_id;
 if not coalesce((new.body->>'enabled')::boolean,false) or event not in ('arrival','departure') then return new; end if;
 for r in select record_id,body from public.vd_admin_records where kind='reservation' and body->>'status' in ('Confirmed','Checked in','Completed') loop
  if exists(select 1 from public.vd_email_jobs where reservation_id=r.record_id and template_id=new.record_id and status in ('sent','sending')) then continue; end if;
  select body->>'timezone' into tz from public.vd_admin_records where kind='package' and record_id=r.body->>'packageId';
  if tz is null or not exists(select 1 from pg_timezone_names where name=tz) then tz:='America/New_York'; end if;
  due:=(((case when event='arrival' then r.body->>'checkin' else r.body->>'checkout' end)::date+(new.body->>'days')::integer)+time '09:00') at time zone tz;
  if due>now() then perform vd_private.enqueue(r.body,new.record_id,due,r.record_id||':'||new.record_id||':rule:'||new.updated_at::text); end if;
 end loop;
 return new;
end $$;
revoke all on function vd_private.reschedule_rule() from public,anon,authenticated;
drop trigger if exists vd_rule_update on public.vd_admin_records;
create trigger vd_rule_update after update on public.vd_admin_records for each row execute function vd_private.reschedule_rule();

-- Only the email worker service role can claim and finalize jobs.
create or replace function public.vd_claim_email_jobs()
returns setof public.vd_email_jobs language sql security invoker set search_path='' as $$
  update public.vd_email_jobs set status='sending',attempts=attempts+1,lease_until=now()+interval '5 minutes'
  where id in (select id from public.vd_email_jobs where status='queued' and due_at<=now() and attempts<5 order by due_at for update skip locked limit 20)
  returning *
$$;
revoke all on function public.vd_claim_email_jobs() from public,anon,authenticated;
grant execute on function public.vd_claim_email_jobs() to service_role;
grant select,insert,update on public.vd_email_jobs to service_role;
grant all on public.vd_admin_records,public.vd_staff,public.vd_policy_acceptances to service_role;
commit;
