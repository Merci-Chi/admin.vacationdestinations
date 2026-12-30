alter table public.vd_calendar_state add column generation uuid, add column snapshot_at timestamptz;
create table public.vd_calendar_jobs(
 slot_id uuid primary key references public.vd_call_slots(id) on delete cascade,
 desired text not null check(desired in ('upsert','delete')),
 revision bigint not null default 1, pending boolean not null default true,
 attempts int not null default 0, next_attempt_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
alter table public.vd_calendar_jobs enable row level security;
revoke all on public.vd_calendar_jobs from public,anon,authenticated;
grant all on public.vd_calendar_jobs to service_role;
create function vd_private.queue_google_call() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.status='booked' and (old.status is distinct from new.status or old.starts_at is distinct from new.starts_at or old.ends_at is distinct from new.ends_at)
 or (new.status='cancelled' and old.status='booked') then
  insert into public.vd_calendar_jobs(slot_id,desired) values(new.id,case when new.status='cancelled' then 'delete' else 'upsert' end)
  on conflict(slot_id) do update set desired=excluded.desired,revision=public.vd_calendar_jobs.revision+1,pending=true,attempts=0,next_attempt_at=now(),updated_at=now();
 end if;
 return new;
end $$;
revoke all on function vd_private.queue_google_call() from public,anon,authenticated;
create trigger vd_queue_google_call after update on public.vd_call_slots for each row execute function vd_private.queue_google_call();

create function public.vd_apply_google_calendar_snapshot(p_connected boolean,p_account text,p_generation uuid,p_busy jsonb,p_snapshot_at timestamptz) returns boolean
language plpgsql security invoker set search_path='' as $$
declare previous public.vd_calendar_state;
begin
 perform pg_advisory_xact_lock(721604230);
 select * into previous from public.vd_calendar_state where id=1 for update;
 if previous.snapshot_at is not null and p_snapshot_at<previous.snapshot_at then return false;end if;
 if p_connected then
  if p_generation is null or p_account is null or jsonb_typeof(p_busy)<>'array' or jsonb_array_length(p_busy)>20000 then raise exception 'Invalid Google snapshot';end if;
  if previous.generation is distinct from p_generation then
   insert into public.vd_calendar_jobs(slot_id,desired)
   select id,case when status='cancelled' then 'delete' else 'upsert' end from public.vd_call_slots where starts_at>now() and inquiry_id is not null and status in ('booked','cancelled')
   on conflict(slot_id) do update set desired=excluded.desired,revision=public.vd_calendar_jobs.revision+1,pending=true,attempts=0,next_attempt_at=now(),updated_at=now();
  end if;
  delete from public.vd_calendar_busy;
  insert into public.vd_calendar_busy(starts_at,ends_at)
  select (b->>'start')::timestamptz,(b->>'end')::timestamptz from jsonb_array_elements(p_busy) b
  where (b->>'end')::timestamptz>(b->>'start')::timestamptz on conflict do nothing;
  update public.vd_calendar_state set connected=true,generation=p_generation,account_email=p_account,status='connected',last_synced_at=now(),snapshot_at=p_snapshot_at,updated_at=now() where id=1;
 else
  delete from public.vd_calendar_busy;
  update public.vd_calendar_state set connected=false,generation=null,account_email=null,status='not_connected',last_synced_at=null,snapshot_at=p_snapshot_at,updated_at=now() where id=1;
 end if;
 return true;
end $$;
revoke all on function public.vd_apply_google_calendar_snapshot(boolean,text,uuid,jsonb,timestamptz) from public,anon,authenticated;
grant execute on function public.vd_apply_google_calendar_snapshot(boolean,text,uuid,jsonb,timestamptz) to service_role;
