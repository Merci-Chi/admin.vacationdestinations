-- Apply ONLY to the Steady Hands portal project after explicit authorization.
create table if not exists public.vd_mail_relay_receipts (
 job_id uuid primary key,
 payload_hash text not null check (length(payload_hash)=64),
 status text not null check (status in ('sending','sent','failed')),
 provider_id text,
 created_at timestamptz not null default now()
);
alter table public.vd_mail_relay_receipts enable row level security;
revoke all on public.vd_mail_relay_receipts from public,anon,authenticated;
grant select,insert,update on public.vd_mail_relay_receipts to service_role;
