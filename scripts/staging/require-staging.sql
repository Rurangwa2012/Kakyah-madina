-- Stops a staging job unless the database itself says staging.
\set ON_ERROR_STOP on
do $$
begin
  if coalesce((select kind from public.deployment_environment where id = 'env'), '') <> 'staging' then
    raise exception 'This database is not marked staging; refusing to run staging tests';
  end if;
end $$;
select 'environment' as check, kind from public.deployment_environment where id = 'env';
