-- READ-ONLY checks after applying the Phase 1A migrations (safe to run in production).
-- Every row should show ok = true.

select 'no public function executable by anon' as check,
       count(*) = 0 as ok
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
union all
select 'bump_daily_summary not callable by signed-in users',
       not has_function_privilege('authenticated', p.oid, 'execute')
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'bump_daily_summary'
union all
select 'next_order_number not callable by signed-in users',
       not has_function_privilege('authenticated', 'public.next_order_number(text,text)', 'execute')
union all
select 'anon has no table privileges',
       count(*) = 0
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r'
  and (has_table_privilege('anon', c.oid, 'select') or has_table_privilege('anon', c.oid, 'insert')
       or has_table_privilege('anon', c.oid, 'update') or has_table_privilege('anon', c.oid, 'delete'))
union all
select 'daily_summaries not writable by signed-in users',
       not has_table_privilege('authenticated', 'public.daily_summaries', 'update')
   and not has_table_privilege('authenticated', 'public.daily_summaries', 'delete')
union all
select 'profile guard trigger present',
       exists (select 1 from pg_trigger where tgname = 'profiles_guard' and not tgisinternal)
union all
select 'audit identity trigger present',
       exists (select 1 from pg_trigger where tgname = 'audit_logs_stamp' and not tgisinternal)
union all
select 'no client write policy on daily_summaries / counters / receipts',
       not exists (select 1 from pg_policies where schemaname = 'public'
                   and policyname in ('summary_write', 'counters_all', 'receipts_table_write'))
union all
select 'no client write policy on receipt files',
       not exists (select 1 from pg_policies where schemaname = 'storage'
                   and policyname in ('receipts_write', 'receipts_update'))
union all
select 'at least one active owner',
       exists (select 1 from public.profiles where role = 'owner' and active)
union all
select 'RLS enabled on every public table',
       not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                   where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity);
