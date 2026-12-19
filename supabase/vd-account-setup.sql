begin;
alter table public.vd_staff
  add column if not exists setup_required boolean not null default false,
  add column if not exists setup_completed_at timestamptz,
  add column if not exists setup_lock_until timestamptz;
alter table public.vd_staff alter column setup_required set default true;

create or replace function public.vd_staff_role()
returns text language sql stable set search_path to ''
as $$
  select role from public.vd_staff
  where user_id = auth.uid() and active and not setup_required
    and (setup_completed_at is null or
      coalesce((auth.jwt()->>'iat')::bigint,0) > floor(extract(epoch from setup_completed_at)))
$$;
commit;
