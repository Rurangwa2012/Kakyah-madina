-- Stops a staging job unless the database itself says staging.
\set ON_ERROR_STOP on
select case when kind = 'staging' then 'staging' else (1 / 0)::text end as environment
from public.deployment_environment where id = 'env';
