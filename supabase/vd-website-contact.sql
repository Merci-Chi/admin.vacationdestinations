-- Website contact configuration, callback inquiries and consent-based aggregate reporting.
-- Run after the existing VD staff/admin schema. Additive: does not alter payments.

create table if not exists public.vd_website_contact (
  id smallint primary key default 1 check (id=1),
  phone text not null default '863-345-0578' check (phone ~ '^[+]?[0-9 ().-]{7,25}$' and length(regexp_replace(phone,'[^0-9]','','g')) between 10 and 15),
  button_text text not null default 'Call Jennifer' check (length(trim(button_text)) between 1 and 40),
  email text not null default 'reservations@vacationdestinationsfl.com' check (length(email)<=254 and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  business_hours text not null default '' check (length(business_hours)<=160),
  show_header boolean not null default true,
  show_floating boolean not null default true,
  show_packages boolean not null default true,
  show_footer boolean not null default true,
  enable_callback boolean not null default true,
  enable_analytics boolean not null default true
);
insert into public.vd_website_contact(id) values(1) on conflict do nothing;
alter table public.vd_website_contact enable row level security;
revoke all on public.vd_website_contact from anon,authenticated;
grant select on public.vd_website_contact to anon,authenticated;
grant update(phone,button_text,email,business_hours,show_header,show_floating,show_packages,show_footer,enable_callback,enable_analytics) on public.vd_website_contact to authenticated;
create policy vd_contact_read on public.vd_website_contact for select to anon,authenticated using(id=1);
create policy vd_contact_manage on public.vd_website_contact for update to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager')) with check(id=1 and (select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager'));

create table if not exists public.vd_inquiries (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  name text not null check(length(trim(name)) between 1 and 120),
  phone text not null check(phone ~ '^[+]?[0-9 ().-]{7,25}$' and length(regexp_replace(phone,'[^0-9]','','g')) between 10 and 15),
  email text not null default '' check(length(email)<=254 and (email='' or email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')),
  package_interest text not null default '' check(length(package_interest)<=160),
  guest_message text not null default '' check(length(guest_message)<=600),
  source text not null default 'Website' check(source in ('Website','Phone','Facebook','Messenger','Returning customer','Referral','Other','Unknown')),
  is_callback boolean not null default true,
  status text not null default 'New' check(status in ('New','Follow-up','Converted','Closed')),
  assigned_agent text not null default '' check(length(assigned_agent)<=120),
  internal_notes text not null default '' check(length(internal_notes)<=4000),
  follow_up date,
  reservation_id text check(length(reservation_id)<=120)
);
create index if not exists vd_inquiries_created on public.vd_inquiries(created_at desc);
create unique index if not exists vd_callback_once_daily on public.vd_inquiries(regexp_replace(phone,'[^0-9]','','g'),((created_at at time zone 'UTC')::date)) where is_callback;
alter table public.vd_inquiries enable row level security;
revoke all on public.vd_inquiries from anon,authenticated;
grant insert(name,phone,email,package_interest,guest_message) on public.vd_inquiries to anon;
grant select,insert on public.vd_inquiries to authenticated;
grant update(name,phone,email,package_interest,guest_message,source,status,assigned_agent,internal_notes,follow_up,reservation_id) on public.vd_inquiries to authenticated;
create policy vd_inquiries_submit on public.vd_inquiries for insert to anon with check(is_callback and source='Website' and status='New' and assigned_agent='' and internal_notes='' and follow_up is null and reservation_id is null and exists(select 1 from public.vd_website_contact where id=1 and enable_callback));
create policy vd_inquiries_read on public.vd_inquiries for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));
create policy vd_inquiries_staff_insert on public.vd_inquiries for insert to authenticated with check ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent') and not is_callback);
create policy vd_inquiries_staff_update on public.vd_inquiries for update to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent')) with check ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent'));

create table if not exists public.vd_website_events (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  event text not null check(event in ('page_view','phone_click')),
  page text not null check(length(page)<=120 and page ~ '^/[a-zA-Z0-9/_.-]*$')
);
create index if not exists vd_website_events_recent on public.vd_website_events(occurred_at desc);
alter table public.vd_website_events enable row level security;
revoke all on public.vd_website_events from anon,authenticated;
grant insert(event,page) on public.vd_website_events to anon;
grant select on public.vd_website_events to authenticated;
create policy vd_event_submit on public.vd_website_events for insert to anon with check(exists(select 1 from public.vd_website_contact where id=1 and enable_analytics));
create policy vd_event_staff on public.vd_website_events for select to authenticated using ((select auth.jwt()->>'aal') in ('aal1','aal2') and (select public.vd_staff_role()) in ('owner','manager','agent','viewer'));

create or replace function public.vd_website_report()
returns table(page text,event text,total bigint)
language sql stable security invoker set search_path='' as $$
  select e.page,e.event,count(*) from public.vd_website_events e
  where e.occurred_at>=now()-interval '30 days'
  group by e.page,e.event order by count(*) desc;
$$;
revoke all on function public.vd_website_report() from public,anon;
grant execute on function public.vd_website_report() to authenticated;

grant all on public.vd_website_contact,public.vd_inquiries,public.vd_website_events to service_role;
