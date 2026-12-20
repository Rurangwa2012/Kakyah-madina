-- Runs ONLY on local `supabase db reset` (never in staging or production).
-- Marks this database as a local development database so synthetic test accounts are allowed
-- and the app shows the "local" environment indicator.
do $$
begin
  if to_regclass('public.deployment_environment') is not null then
    update public.deployment_environment set kind = 'local', marked_at = public.now_ms() where id = 'env';
  end if;
end;
$$;
