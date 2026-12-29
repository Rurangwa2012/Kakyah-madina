-- Phase 3C: table privileges are explicit and minimal (staging compatibility). LOCAL OR STAGING DATABASE ONLY.
begin;
select plan(5);

select is((select count(*)::int from information_schema.role_table_grants
           where table_schema = 'public' and grantee = 'anon'), 0,
  'P1 anon holds no privilege on any public table');
select is((select count(*)::int from information_schema.role_table_grants
           where table_schema = 'public' and grantee = 'authenticated'
             and privilege_type in ('TRUNCATE', 'TRIGGER', 'REFERENCES')), 0,
  'P2 signed-in users cannot truncate, add triggers to or reference public tables');
select ok(has_table_privilege('authenticated', 'public.settlement_reports', 'select')
  and has_table_privilege('authenticated', 'public.supplier_payments', 'select'),
  'P3 tables created before the explicit grants are readable (rows still filtered by RLS)');
select ok(not has_table_privilege('authenticated', 'public.payments', 'insert')
  and not has_table_privilege('authenticated', 'public.daily_summaries', 'insert')
  and not has_table_privilege('authenticated', 'public.receipts', 'insert'),
  'P4 clients still cannot write payments, daily summaries or receipts directly');
select is((select count(*)::int from pg_class c where c.relnamespace = 'public'::regnamespace
           and c.relkind in ('r', 'p') and not has_table_privilege('service_role', c.oid, 'select')), 0,
  'P5 the server role can read every public table');

select * from finish();
rollback;
