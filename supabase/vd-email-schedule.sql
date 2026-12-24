-- Client Sites ONLY. Run after relay health and a controlled delivery test succeed.
-- First store the same VD_WORKER_SECRET in Supabase Vault as vd_email_worker_secret.
do $$begin
 if not exists(select 1 from vault.secrets where name='vd_email_worker_secret') then
  raise exception 'Configure the worker secret in Vault first';
 end if;
 if not exists(select 1 from public.vd_integration_status where provider='google-workspace' and status='connected' and checked_at>now()-interval '10 minutes') then
  raise exception 'Verify the authorized Gmail relay first';
 end if;
end$$;
select cron.schedule('vd-email-worker','* * * * *',$job$
 select net.http_post(
  url:='https://wfxuxrvygyzonkflpwoq.supabase.co/functions/v1/vd-email-worker',
  headers:=jsonb_build_object('Content-Type','application/json','x-vd-worker-secret',(select decrypted_secret from vault.decrypted_secrets where name='vd_email_worker_secret')),
  body:='{}'::jsonb,
  timeout_milliseconds:=50000
 );
$job$);
