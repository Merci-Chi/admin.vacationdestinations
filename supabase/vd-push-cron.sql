select cron.schedule('vd-push-worker-every-minute','* * * * *',$push$
with stamp as materialized (select floor(extract(epoch from clock_timestamp()))::bigint::text ts),
key as materialized (select decrypted_secret secret from vault.decrypted_secrets where name='vd_email_worker_secret')
select net.http_post(url:='https://wfxuxrvygyzonkflpwoq.supabase.co/functions/v1/vd-push-worker',
 headers:=jsonb_build_object('Content-Type','application/json','x-vd-cron-timestamp',stamp.ts,'x-vd-cron-signature',encode(extensions.hmac('vd-push-worker:process:'||stamp.ts,key.secret,'sha256'),'hex')),
 body:='{}'::jsonb,timeout_milliseconds:=90000)
from stamp cross join key where not exists(select 1 from public.vd_push_keys where id=1) or exists(select 1 from public.vd_push_jobs where (status='queued' or (status='sending' and lease_until<now())) and attempts<3 and created_at>now()-interval '24 hours');
$push$);
