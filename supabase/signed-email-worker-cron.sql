-- Client Sites project wfxuxrvygyzonkflpwoq only.
-- Requires the signed-cron-capable vd-email-worker and existing Vault entry vd_email_worker_secret.
-- Replaces unsigned scheduling instructions; no reusable secret is sent in the HTTP headers.
-- Do not create a second scheduler if one already invokes vd-email-worker.
do $check$
begin
  if not exists (select 1 from vault.secrets where name='vd_email_worker_secret') then
    raise exception 'Configure the worker secret in Vault first';
  end if;
  if exists (select 1 from cron.job where active and command ilike '%vd-email-worker%' and jobname is distinct from 'vd-email-worker-every-minute') then
    raise exception 'An additional email worker schedule already exists; review it first';
  end if;
end
$check$;
select cron.schedule('vd-email-worker-every-minute','* * * * *',$vd_cron$
with stamp as materialized (select floor(extract(epoch from clock_timestamp()))::bigint::text as ts),
key as materialized (select decrypted_secret as secret from vault.decrypted_secrets where name='vd_email_worker_secret')
select net.http_post(
  url:='https://wfxuxrvygyzonkflpwoq.supabase.co/functions/v1/vd-email-worker',
  headers:=jsonb_build_object(
    'Content-Type','application/json',
    'x-vd-cron-action','process',
    'x-vd-cron-timestamp',stamp.ts,
    'x-vd-cron-signature',encode(extensions.hmac('vd-email-worker:process:'||stamp.ts,key.secret,'sha256'),'hex')
  ),
  body:='{"action":"process"}'::jsonb,
  timeout_milliseconds:=90000
) as request_id
from stamp cross join key
where exists (
 select 1 from public.vd_email_jobs
 where (status='queued' and due_at<=now() and attempts<5)
 or (status='sending' and lease_until<now())
);
$vd_cron$);
