-- READ-ONLY checks after applying the two Phase 3C migrations (safe to run in staging or production).
-- Every row should show ok = true. Live accounting stays OFF: no legal entity is activated by a migration.

select 'live posting is off for every legal entity (activation is a separate, verified step)' as check,
       not exists (select 1 from public.legal_entities where ledger_active) as ok
union all
select 'audit log is chained (trigger present) and cannot be truncated or edited by clients',
       exists (select 1 from pg_trigger where tgname = 'audit_logs_zchain' and not tgisinternal)
   and exists (select 1 from pg_trigger where tgname = 'audit_logs_no_truncate' and not tgisinternal)
   and not has_table_privilege('authenticated', 'public.audit_logs', 'update')
   and not has_table_privilege('authenticated', 'public.audit_logs', 'delete')
union all
select 'audit chain anchor recorded for the rows written before the chain',
       exists (select 1 from public.audit_chain_anchor)
union all
select 'branch scope policies on operational and journal tables',
       (select count(*) from pg_policies where schemaname = 'public' and policyname like '%\_branch_scope' escape '\') >= 11
union all
select 'period rows are locked while posting (FOR SHARE)',
       pg_get_functiondef('public.ledger_period_for(uuid,date)'::regprocedure) like '%for share%'
union all
select 'automatic posting refuses an inactive ledger (events wait as blocked, never lost)',
       pg_get_functiondef('public.ledger_post(uuid,uuid,date,text,text,uuid,text,text,text,jsonb,uuid,uuid,uuid,uuid)'::regprocedure)
         like '%Live posting is not activated%'
union all
select 'legacy expenses of the migration window are queued (not silently excluded)',
       pg_get_functiondef('public.ledger_enqueue_history(uuid,date)'::regprocedure) like '%''legacy''%'
union all
select 'owner loan account 2630 in the template and every entity chart',
       exists (select 1 from public.account_templates where code = '2630')
   and not exists (select 1 from public.legal_entities e
                   where not exists (select 1 from public.ledger_accounts a where a.legal_entity_id = e.id and a.code = '2630'))
union all
select 'new tables have row level security and no client write access',
       (select bool_and(c.relrowsecurity) from pg_class c where c.oid in ('public.owner_transactions'::regclass, 'public.supplier_credit_notes'::regclass,
          'public.opening_balance_items'::regclass, 'public.reconciliation_items'::regclass, 'public.ledger_activation_reviews'::regclass))
   and not has_table_privilege('authenticated', 'public.owner_transactions', 'insert')
   and not has_table_privilege('authenticated', 'public.opening_balance_items', 'insert')
   and not has_table_privilege('authenticated', 'public.legal_entities', 'update')
union all
select 'nothing new is granted to anon',
       not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef
                   and has_function_privilege('anon', p.oid, 'execute'))
union all
select 'existing reconciliations keep their difference as unexplained (nothing assumed explained)',
       not exists (select 1 from public.account_reconciliations where unexplained_halalas is null
                   or (explained_halalas = 0 and unexplained_halalas <> -difference_halalas))
union all
select 'no owner transaction, credit note or opening item was created by the migration',
       (select count(*) from public.owner_transactions) + (select count(*) from public.supplier_credit_notes)
       + (select count(*) from public.opening_balance_items) = 0;
