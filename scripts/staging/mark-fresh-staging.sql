-- Marks a NEW, EMPTY project as staging right after its first migration. Refuses a database that
-- already holds business records, so it can never relabel production (whose marker says production).
\set ON_ERROR_STOP on
do $$
begin
  if (select kind from public.deployment_environment where id = 'env') = 'staging' then
    raise notice 'Already marked staging';
    return;
  end if;
  if exists (select 1 from public.orders) or exists (select 1 from public.payments)
     or exists (select 1 from public.group_orders) or exists (select 1 from public.expenses) then
    raise exception 'This database holds business records; refusing to mark it as staging';
  end if;
  update public.deployment_environment set kind = 'staging', marked_at = public.now_ms() where id = 'env';
end $$;
select 'environment' as check, kind from public.deployment_environment;
