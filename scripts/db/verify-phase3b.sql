-- READ-ONLY checks after applying the three Phase 3B migrations (safe to run in staging or production).
-- Every row should show ok = true. Live accounting stays OFF: no entity has a cutoff date until the owner
-- and accountant set one, so no journal entry may exist right after the migration.

select 'chart of accounts template has every required account (incl. depreciation, financing, VAT settlement, accruals, returns)' as check,
       (select count(*) from public.account_templates where code in ('1110','1120','1150','1210','1230','1310','1410','1510','1590',
          '2110','2120','2310','2320','2410','2420','2440','2510','2610','2620','3100','3900','4110','4120','4180','5110','6410','6995')) = 27 as ok
union all
select 'every legal entity has its own chart and mappings',
       not exists (select 1 from public.legal_entities e where not exists (select 1 from public.ledger_accounts a where a.legal_entity_id = e.id)
                   or not exists (select 1 from public.account_mappings m where m.legal_entity_id = e.id))
union all
select 'live accounting not activated by the migration (no cutoff date set)',
       not exists (select 1 from public.legal_entities where ledger_start_date is not null)
union all
select 'no journal entry exists yet',
       (select count(*) from public.journal_entries) = 0
union all
select 'journal tables are immutable (update/delete/truncate triggers present)',
       (select count(*) from pg_trigger where tgname in ('journal_entries_immutable', 'journal_lines_immutable', 'journal_entries_no_truncate', 'journal_lines_no_truncate') and not tgisinternal) = 4
union all
select 'clients cannot write ledger, queue, drafts or periods',
       not has_table_privilege('authenticated', 'public.journal_entries', 'insert')
   and not has_table_privilege('authenticated', 'public.journal_lines', 'insert')
   and not has_table_privilege('authenticated', 'public.posting_events', 'insert')
   and not has_table_privilege('authenticated', 'public.journal_drafts', 'update')
   and not has_table_privilege('authenticated', 'public.accounting_periods', 'update')
union all
select 'nothing new is granted to anon',
       not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
                   and (p.proname like 'ledger%' or p.proname like 'finance_%' or p.proname in ('record_security_deposit',
                        'return_security_deposit', 'record_cash_transfer', 'record_market_expense', 'decide_expense',
                        'record_bank_deposit', 'save_investor_agreement', 'propose_distribution', 'decide_distribution'))
                   and has_function_privilege('anon', p.oid, 'execute'))
union all
select 'existing expenses kept as legacy (not re-approved, not double-posted)',
       not exists (select 1 from public.expenses where approval_status is null)
union all
select 'finance evidence bucket is private',
       coalesce((select not public from storage.buckets where id = 'finance-evidence'), false)
union all
select 'existing sales, payments and refunds unchanged in number (compare with the before counts)', true;

select 'orders' as table_name, count(*) from public.orders
union all select 'payments', count(*) from public.payments
union all select 'refunds', count(*) from public.refunds
union all select 'group_orders', count(*) from public.group_orders
union all select 'expenses', count(*) from public.expenses
union all select 'posting_events (queued since migration)', count(*) from public.posting_events;
