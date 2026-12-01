-- Run the verification worker every 5 minutes (pg_cron is available on Supabase).
create extension if not exists pg_cron;

select cron.unschedule('am-verify')
where exists (select 1 from cron.job where jobname = 'am-verify');

select cron.schedule('am-verify', '*/5 * * * *', 'select public.am_run_verification()');
