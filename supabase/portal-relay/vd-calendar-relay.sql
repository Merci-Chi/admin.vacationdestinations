-- Separate calendar credentials; no access to existing email tokens.
create table public.vd_calendar_oauth_states(
 state_hash text primary key, verifier text not null, expires_at timestamptz not null
);
create table public.vd_calendar_connection(
 id int primary key check(id=1), email text not null, encrypted_credentials text not null,
 generation uuid not null default gen_random_uuid(), updated_at timestamptz not null default now()
);
alter table public.vd_calendar_oauth_states enable row level security;
alter table public.vd_calendar_connection enable row level security;
revoke all on public.vd_calendar_oauth_states,public.vd_calendar_connection from public,anon,authenticated;
grant all on public.vd_calendar_oauth_states,public.vd_calendar_connection to service_role;
