-- Marks a NON-production database (staging) so the app shows the staging indicator and
-- synthetic test accounts are allowed. Never run against production.
--
--   psql "$STAGING_DATABASE_URL" -v kind=staging -f scripts/db/mark-environment.sql
\set ON_ERROR_STOP on
select case when :'kind' in ('local', 'staging') then 'ok' else 1/0 end as allowed_kind;
update public.deployment_environment set kind = :'kind', marked_at = public.now_ms() where id = 'env';
select kind from public.deployment_environment;
