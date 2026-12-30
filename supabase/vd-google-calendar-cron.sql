select cron.schedule('vd-calendar-sync','*/2 * * * *',$calendar$
with stamp as materialized (select floor(extract(epoch from clock_timestamp()))::bigint::text ts),
key as materialized (select decrypted_secret secret from vault.decrypted_secrets where name='vd_email_worker_secret')
select net.http_post(url:='https://wfxuxrvygyzonkflpwoq.supabase.co/functions/v1/vd-calendar-worker',
 headers:=jsonb_build_object('Content-Type','application/json','x-vd-cron-timestamp',stamp.ts,'x-vd-cron-signature',encode(extensions.hmac('vd-calendar-worker:process:'||stamp.ts,key.secret,'sha256'),'hex')),
 body:='{}'::jsonb,timeout_milliseconds:=90000)
from stamp cross join key;
$calendar$);
