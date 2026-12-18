-- Run after setup.sql and seed.sql; existing records are preserved.
begin;
alter table public.vd_public_packages
 add column if not exists featured boolean not null default false,
 add column if not exists sort_order integer not null default 0,
 add column if not exists rooms integer,
 add column if not exists days integer,
 add column if not exists nights integer,
 add column if not exists adults integer,
 add column if not exists children integer,
 add column if not exists location text,
 add column if not exists resort_name text,
 add column if not exists amenities text,
 add column if not exists eligibility text,
 add column if not exists restrictions text,
 add column if not exists details jsonb not null default '[]',
 add column if not exists photos jsonb not null default '[]';

create or replace function vd_private.validate_package_fields()
returns trigger language plpgsql security definer set search_path='' as $$
declare b jsonb:=new.body; k text; item jsonb;
begin
 if new.kind<>'package' then return new; end if;
 perform pg_advisory_xact_lock(183741,5);
 if coalesce((b->>'featured')::boolean,false) then
  if not coalesce((b->>'published')::boolean,false) then raise exception 'Publish before featuring'; end if;
  if (select count(*) from public.vd_admin_records where kind='package' and record_id<>new.record_id and body->>'featured'='true')>=5 then raise exception 'Only five featured packages are allowed'; end if;
 end if;
 foreach k in array array['rooms','days','nights','adults','children'] loop
  if b->>k is not null and ((b->>k)!~'^[0-9]+$' or (b->>k)::integer>30) then raise exception 'Invalid package quantity'; end if;
 end loop;
 if b->>'sortOrder' is not null and ((b->>'sortOrder')!~'^[0-9]+$' or (b->>'sortOrder')::numeric>2147483647) then raise exception 'Invalid package order'; end if;
 if b ? 'details' then
  if jsonb_typeof(b->'details')<>'array' or jsonb_array_length(b->'details')>100 then raise exception 'Invalid package details'; end if;
  for item in select value from jsonb_array_elements(b->'details') loop
   if jsonb_typeof(item)<>'string' or length(item#>>'{}')>120 then raise exception 'Invalid accommodation detail'; end if;
  end loop;
 end if;
 if b ? 'photos' then
  if jsonb_typeof(b->'photos')<>'array' or jsonb_array_length(b->'photos')>100 then raise exception 'Invalid photo gallery'; end if;
  for item in select value from jsonb_array_elements(b->'photos') loop
   if jsonb_typeof(item)<>'object' or coalesce(item->>'url','') !~ '^https://[^[:space:]]+$|^images/[A-Za-z0-9./%_-]+$' or length(item->>'url')>2048 or length(coalesce(item->>'alt',''))>250 then raise exception 'Invalid photo'; end if;
  end loop;
  if coalesce(b->>'image','')<>'' and not exists(select 1 from jsonb_array_elements(b->'photos') x where x->>'url'=b->>'image') then raise exception 'Cover must be a gallery photo'; end if;
 end if;
 return new;
end $$;
revoke all on function vd_private.validate_package_fields() from public,anon,authenticated;
drop trigger if exists vd_package_validate on public.vd_admin_records;
create trigger vd_package_validate before insert or update on public.vd_admin_records for each row execute function vd_private.validate_package_fields();

create or replace function vd_private.publish_package_fields()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.kind='package' and new.body->>'published'='true' then
  update public.vd_public_packages set featured=coalesce((new.body->>'featured')::boolean,false),
   sort_order=coalesce((new.body->>'sortOrder')::integer,0),rooms=(new.body->>'rooms')::integer,
   days=(new.body->>'days')::integer,nights=(new.body->>'nights')::integer,
   adults=(new.body->>'adults')::integer,children=(new.body->>'children')::integer,
   location=new.body->>'location',resort_name=new.body->>'resortName',amenities=new.body->>'amenities',eligibility=new.body->>'eligibility',restrictions=new.body->>'restrictions',details=coalesce(new.body->'details','[]'::jsonb),
   photos=coalesce(new.body->'photos','[]'::jsonb)
   where id=new.record_id;
 end if;
 return new;
end $$;
revoke all on function vd_private.publish_package_fields() from public,anon,authenticated;
drop trigger if exists vd_publish_package_fields on public.vd_admin_records;
create trigger vd_publish_package_fields after insert or update on public.vd_admin_records for each row execute function vd_private.publish_package_fields();

-- Preserve initial catalog order; preselect the first five published packages only if never featured.
with ranks as (
 select record_id,row_number() over(order by coalesce(array_position(array['pkg-orlando-florida-std','pkg-orlando-fl-ste','pkg-daytona-beach-fl','package-hilton-head','pkg-las-vegas-nv','pkg-gatlinburg','intpkg-cancun-mx','pkg-branson-mo','intpkg-freeport-bahamas','intpkg-cabo-san-lucas-mx','pkg-westgate-town-center-1br','pkg-westgate-town-center-2br','package-orlando-fl-the-club-at-holiday-inn-resort-by-kissimmee-park','pkg-virginia-beach','pkg-westgate-cocoa-beach','pkg-villa-del-palmar-cancun'],record_id),999),record_id)-1 as pos
 from public.vd_admin_records where kind='package'
), initial as (select not exists(select 1 from public.vd_admin_records where kind='package' and body ? 'featured') as enable)
update public.vd_admin_records p set body=p.body||jsonb_build_object('sortOrder',coalesce((p.body->>'sortOrder')::integer,r.pos),'featured',coalesce((p.body->>'featured')::boolean,(initial.enable and r.pos<5 and p.body->>'published'='true')))
from ranks r cross join initial where p.kind='package' and p.record_id=r.record_id and (not(p.body ? 'sortOrder') or not(p.body ? 'featured'));

/* Populate existing catalog galleries and structured options without replacing edited fields. */
with media(id,defaults) as (values
('pkg-orlando-florida-std',$vd${"rooms":null,"days":5,"nights":4,"adults":null,"children":null,"variant":"1-Bedroom Condo","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-11.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-22.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-23.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-08.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-09.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-10.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-12.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-13.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-15.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-16.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-19.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-20.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-21.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-14.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-17.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-18.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-24.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-01.webp","details":[]}$vd$::jsonb),
('pkg-orlando-fl-ste',$vd${"rooms":null,"days":5,"nights":4,"adults":null,"children":null,"variant":"2-Bedroom Condo","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-11.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-22.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-23.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-08.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-09.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-10.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-12.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-13.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-15.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-16.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-19.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-20.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-21.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-14.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-17.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-18.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-24.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/summer-bay/resort-01.webp","details":[]}$vd$::jsonb),
('pkg-daytona-beach-fl',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"Oceanfront studio","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-09.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-10.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-11.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-08.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/daytona/resort-01.webp","details":[]}$vd$::jsonb),
('package-hilton-head',$vd${"rooms":null,"days":4,"nights":3,"adults":2,"children":2,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/hilton/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/hilton/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/hilton/photo-02.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/hilton/photo-01.webp","details":["4 guests"]}$vd$::jsonb),
('pkg-las-vegas-nv',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-03.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/vegas/photo-01.webp","details":["Up to 4 guests"]}$vd$::jsonb),
('pkg-gatlinburg',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"Studio","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-05.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/gatlinburg/photo-01.webp","details":["Sleeps 4"]}$vd$::jsonb),
('intpkg-cancun-mx',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/cancun/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/cancun/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/cancun/photo-03.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/cancun/photo-02.webp","details":["Sleeps 4","2 queen beds"]}$vd$::jsonb),
('pkg-branson-mo',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"2-Bedroom Villa","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-08.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-07.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/branson/photo-01.webp","details":[]}$vd$::jsonb),
('intpkg-freeport-bahamas',$vd${"rooms":null,"days":5,"nights":4,"adults":null,"children":null,"variant":"Studio","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/freeport/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/freeport/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/freeport/photo-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/freeport/photo-02.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/freeport/photo-01.webp","details":["2 guests","Taxes included"]}$vd$::jsonb),
('intpkg-cabo-san-lucas-mx',$vd${"rooms":null,"days":4,"nights":3,"adults":2,"children":2,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/dominican/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/dominican/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/dominican/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/dominican/photo-04.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/dominican/photo-01.webp","details":["4 guests"]}$vd$::jsonb),
('pkg-westgate-town-center-1br',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"1-Bedroom Condo","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/westgate-town-center.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/westgate-town-center.webp","details":[]}$vd$::jsonb),
('pkg-westgate-town-center-2br',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"2-Bedroom Condo","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/westgate-town-center.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/westgate-town-center.webp","details":[]}$vd$::jsonb),
('package-orlando-fl-the-club-at-holiday-inn-resort-by-kissimmee-park',$vd${"rooms":null,"days":4,"nights":3,"adults":null,"children":null,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-09.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-08.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/holiday/photo-01.webp","details":["Sleeps 4"]}$vd$::jsonb),
('pkg-virginia-beach',$vd${"rooms":null,"days":4,"nights":3,"adults":2,"children":2,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-01.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-03.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-04.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-05.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-10.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-06.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-07.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-08.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-02.webp","alt":""},{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-11.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/virginia/photo-01.webp","details":["4 guests"]}$vd$::jsonb),
('pkg-westgate-cocoa-beach',$vd${"rooms":null,"days":3,"nights":2,"adults":null,"children":null,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/westgate-cocoa-beach.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/westgate-cocoa-beach.webp","details":[]}$vd$::jsonb),
('pkg-villa-del-palmar-cancun',$vd${"rooms":null,"days":5,"nights":4,"adults":2,"children":2,"variant":"","photos":[{"url":"https://merci-chi.github.io/vacationdestinations/images/packages/villa-del-palmar-cancun.webp","alt":""}],"image":"https://merci-chi.github.io/vacationdestinations/images/packages/villa-del-palmar-cancun.webp","details":[]}$vd$::jsonb)
)
update public.vd_admin_records p set body=media.defaults||p.body||jsonb_build_object('image',case when coalesce(p.body->>'image','')='' or p.body->>'image' like 'images/%' then media.defaults->>'image' else p.body->>'image' end)
from media where p.kind='package' and p.record_id=media.id and not(p.body ? 'photos') and (coalesce(p.body->>'image','')='' or p.body->>'image' like 'images/%' or p.body->>'image'=media.defaults->>'image');

create or replace function vd_private.vd_reorder_packages(p_ids text[])
returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or auth.jwt()->>'aal' is distinct from 'aal2' or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager')) then raise exception 'Manager permission required'; end if;
 perform pg_advisory_xact_lock(183741,5);
 if p_ids is null or cardinality(p_ids)<>(select count(*) from public.vd_admin_records where kind='package')
  or cardinality(p_ids)<>(select count(distinct id) from unnest(p_ids) id)
  or exists(select 1 from unnest(p_ids) x where not exists(select 1 from public.vd_admin_records where kind='package' and record_id=x)) then raise exception 'Package list changed; reload and try again'; end if;
 update public.vd_admin_records p set body=jsonb_set(body,'{sortOrder}',to_jsonb((x.ord-1)::integer),true)
 from unnest(p_ids) with ordinality x(id,ord) where p.kind='package' and p.record_id=x.id;
end $$;
revoke all on function vd_private.vd_reorder_packages(text[]) from public,anon;
grant execute on function vd_private.vd_reorder_packages(text[]) to authenticated;
create or replace function public.vd_reorder_packages(p_ids text[])
returns void language sql security invoker set search_path='' as $$select vd_private.vd_reorder_packages(p_ids)$$;
revoke all on function public.vd_reorder_packages(text[]) from public,anon;
grant execute on function public.vd_reorder_packages(text[]) to authenticated;

create or replace function vd_private.vd_queue_reviewed_email(p_reservation text,p_template text,p_subject text,p_body text,p_request_id text,p_recipient text)
returns void language plpgsql security definer set search_path='' as $$
declare r jsonb; t jsonb; k text;
begin
 if auth.uid() is null or auth.jwt()->>'aal' is distinct from 'aal2' or not exists(select 1 from public.vd_staff where user_id=auth.uid() and active and role in ('owner','manager','agent')) then raise exception 'Staff permission required'; end if;
 if p_request_id is null or p_request_id !~ '^[A-Za-z0-9-]{8,100}$' then raise exception 'Invalid request ID'; end if;
 if p_subject is null or length(btrim(p_subject))=0 or length(p_subject)>250 or p_subject ~ '[\r\n]' or p_body is null or length(btrim(p_body))=0 or length(p_body)>30000 then raise exception 'Invalid email text'; end if;
 select body into r from public.vd_admin_records where kind='reservation' and record_id=p_reservation;
 select body into t from public.vd_admin_records where kind='template' and record_id=p_template;
 if r is null or t is null or t->>'group' in ('Authentication','Marketing') then raise exception 'Reservation or template unavailable'; end if;
 if coalesce(r->>'email','')='' or r->>'email' is distinct from p_recipient then raise exception 'Recipient changed; review again'; end if;
 if r->>'status' in ('Cancelled','Declined','Expired') and p_template not in ('cancelled','declined','expired') then raise exception 'Reservation closed'; end if;
 if p_template in ('confirmation','welcome','checkin','reminder-30','reminder-14','checkout','presentation','thanks','review','updated') and r->>'status' not in ('Confirmed','Checked in','Completed') then raise exception 'Confirmed booking required'; end if;
 k:=p_reservation||':'||p_template||':reviewed:'||auth.uid()::text||':'||p_request_id;
 perform pg_advisory_xact_lock(hashtext(p_reservation),hashtext(p_template));
 if exists(select 1 from public.vd_email_jobs where dedupe_key=k) then return; end if;
 if exists(select 1 from public.vd_email_jobs where reservation_id=p_reservation and template_id=p_template and created_at>now()-interval '1 minute' and status<>'cancelled') then raise exception 'A matching email was recently queued'; end if;
 insert into public.vd_email_jobs(reservation_id,template_id,recipient,subject,body,due_at,dedupe_key)
 values(p_reservation,p_template,r->>'email',p_subject,p_body,now(),k) on conflict(dedupe_key) do nothing;
end $$;
revoke all on function vd_private.vd_queue_reviewed_email(text,text,text,text,text,text) from public,anon;
grant execute on function vd_private.vd_queue_reviewed_email(text,text,text,text,text,text) to authenticated;
create or replace function public.vd_queue_reviewed_email(p_reservation text,p_template text,p_subject text,p_body text,p_request_id text,p_recipient text)
returns void language sql security invoker set search_path='' as $$select vd_private.vd_queue_reviewed_email(p_reservation,p_template,p_subject,p_body,p_request_id,p_recipient)$$;
revoke all on function public.vd_queue_reviewed_email(text,text,text,text,text,text) from public,anon;
grant execute on function public.vd_queue_reviewed_email(text,text,text,text,text,text) to authenticated;

-- Prevent staff from bypassing the reviewed-email endpoint through the legacy RPC.
revoke execute on function public.vd_queue_manual_email(text,text) from authenticated;
revoke execute on function vd_private.manual_email(text,text) from authenticated;

-- Public resort imagery only. No guest documents in this bucket.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('vd-package-media','vd-package-media',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do nothing;
drop policy if exists vd_package_media_upload on storage.objects;
create policy vd_package_media_upload on storage.objects for insert to authenticated with check
(bucket_id='vd-package-media' and (storage.foldername(name))[1]='packages' and (select auth.jwt()->>'aal')='aal2' and (select public.vd_staff_role()) in ('owner','manager'));
commit;
