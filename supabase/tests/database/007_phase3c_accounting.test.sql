-- Phase 3C accounting validation (pgTAP). Synthetic data only; everything is rolled back at the end.
-- Covers the owner's Phase 3C scenarios: activation gate, opening balances, legacy expenses in the migration
-- window, advances across VAT periods, invoice before payment, partial refunds, cancellations, receivables,
-- supplier credit notes, rejected drawer expenses, interrupted transactions, duplicates and out-of-order events,
-- cutoff boundaries, zero-cost stock, drawer purchases, explained vs unexplained differences, owner transactions.

begin;
create extension if not exists pgtap with schema extensions;
select plan(71);

create schema if not exists tests;
grant usage on schema tests to anon, authenticated;
create or replace function tests.error_of(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create or replace function tests.as_user(p_uid uuid, p_aal text default 'aal2') returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function tests.flush() returns void language plpgsql as $$
begin
  execute 'set constraints all immediate';
  execute 'set constraints all deferred';
end $$;
create or replace function tests.w(p_n int) returns uuid language sql as $$
  select ('a7000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
create or replace function tests.biz() returns uuid language sql security definer set search_path = public as $$
  select id from public.businesses where code = 'KY-RESTAURANT' $$;
create or replace function tests.entity() returns uuid language sql as $$ select 'c7000000-0000-4000-8000-000000000001'::uuid $$;
create or replace function tests.acct(p_code text) returns uuid language sql security definer set search_path = public as $$
  select id from public.ledger_accounts where legal_entity_id = 'c7000000-0000-4000-8000-000000000001' and code = p_code $$;
create or replace function tests.entry_for(p_type text, p_id uuid, p_event text) returns uuid
language sql security definer set search_path = public as $$
  select id from public.journal_entries where source_type = p_type and source_id = p_id and source_event = p_event $$;
create or replace function tests.lines_of(p_entry uuid) returns text language sql security definer set search_path = public as $$
  select string_agg(a.code || case when l.debit_halalas > 0 then ' D ' || l.debit_halalas else ' C ' || l.credit_halalas end,
                    ', ' order by a.code, l.debit_halalas desc, l.credit_halalas desc)
  from public.journal_lines l join public.ledger_accounts a on a.id = l.account_id where l.entry_id = p_entry $$;
create or replace function tests.balance(p_code text) returns bigint language sql security definer set search_path = public as $$
  select coalesce(sum(debit_halalas - credit_halalas), 0) from public.journal_lines where account_id = tests.acct(p_code) $$;
create or replace function tests.sub_balance(p_code text, p_sub uuid) returns bigint language sql security definer set search_path = public as $$
  select coalesce(sum(debit_halalas - credit_halalas), 0) from public.journal_lines where account_id = tests.acct(p_code) and subledger_id = p_sub $$;
create or replace function tests.payment_entry(p_key text) returns uuid language sql security definer set search_path = public as $$
  select journal_entry_id from public.posting_events where source_type = 'payment'
    and source_id = (select id from public.payments where idempotency_key = p_key) $$;
create or replace function tests.order_by_key(p_key text) returns uuid language sql security definer set search_path = public as $$
  select id from public.orders where idempotency_key = p_key $$;
create or replace function tests.grp(p_name text) returns uuid language sql security definer set search_path = public as $$
  select id from public.group_orders where group_name = p_name $$;
create or replace function tests.exp(p_key text) returns uuid language sql security definer set search_path = public as $$
  select id from public.expenses where idempotency_key = p_key $$;
create or replace function tests.today() returns date language sql security definer set search_path = public as $$ select public.riyadh_today() $$;
create or replace function tests.cutoff() returns date language sql security definer set search_path = public as $$
  select (date_trunc('month', tests.today()) - interval '1 month')::date $$;
create or replace function tests.period(p_start date) returns uuid language sql security definer set search_path = public as $$
  select id from public.accounting_periods where legal_entity_id = 'c7000000-0000-4000-8000-000000000001' and period_start = p_start $$;
create or replace function tests.check_ok(p_period uuid, p_code text) returns boolean language sql security definer set search_path = public as $$
  select (c->>'ok')::boolean from jsonb_array_elements(public.ledger_period_checklist(p_period)->'checks') c where c->>'code' = p_code $$;
grant execute on all functions in schema tests to anon, authenticated;

-- isolation (rolled back): start from empty transactional tables. LOCAL TEST DATABASE ONLY.
truncate public.supplier_payments, public.purchase_items, public.purchases, public.settlement_reports,
  public.payments, public.refunds, public.cash_movements, public.expenses, public.receipts,
  public.orders, public.group_orders, public.daily_summaries, public.shifts, public.posting_events, public.bank_deposits cascade;

-- people: 1 restaurant owner  2 cashier  3 accountant  4 controller A  5 controller B  6 group owner
insert into auth.users (id, email) select tests.w(n), 'p3c-acc-' || n || '@test.invalid' from generate_series(1, 6) n;
update public.profiles set active = true where id in (select tests.w(n) from generate_series(1, 6) n);
select public.service_grant_membership(tests.w(1), 'KY-RESTAURANT', 'restaurant_owner');
select public.service_grant_membership(tests.w(2), 'KY-RESTAURANT', 'restaurant_cashier');
select public.service_grant_membership(tests.w(3), 'KY-RESTAURANT', 'business_accountant');
insert into public.roles (code, name, scope, business_type) values ('p3c_controller', 'P3C controller', 'business', null);
insert into public.role_permissions (role_id, permission_code)
select id, unnest(array['business.access', 'finance.summary', 'finance.reports', 'finance.journal.post', 'finance.adjustment.approve',
  'finance.period.close', 'finance.payment.reconcile', 'finance.expense.approve', 'finance.expense.record']) from public.roles where code = 'p3c_controller';
select public.service_grant_membership(tests.w(4), 'KY-RESTAURANT', 'p3c_controller');
select public.service_grant_membership(tests.w(5), 'KY-RESTAURANT', 'p3c_controller');
insert into public.business_memberships (user_id, business_id, role_id) select tests.w(6), null, id from public.roles where code = 'group_owner';

update public.settings set vat_enabled = true, vat_inclusive = true, vat_rate_basis_points = 1500, require_open_shift = false,
  cashier_max_discount_halalas = 0 where id = 'restaurant';
insert into public.menu (id, name, price_halalas) values
  ('f7000000-0000-4000-8000-000000000001', 'P3C plate', 2300),
  ('f7000000-0000-4000-8000-000000000003', 'P3C group tray', 120000);
insert into public.suppliers (id, name) values ('f7100000-0000-4000-8000-000000000001', 'P3C Supplier');
insert into public.inventory (id, name, quantity, unit, min_stock) values
  ('f7200000-0000-4000-8000-000000000001', 'P3C Rice', 0, 'kg', 1),
  ('f7200000-0000-4000-8000-000000000002', 'P3C Free sample', 0, 'pc', 0),
  ('f7200000-0000-4000-8000-000000000003', 'P3C Old spice', 3, 'kg', 0);
insert into public.legal_entities (id, name, legal_name_en) values (tests.entity(), 'P3C Accounting Entity', 'P3C Accounting Entity (test)');
update public.businesses set legal_entity_id = tests.entity() where code = 'KY-RESTAURANT';

-- old records from before the ledger: a non-drawer expense written before the approval workflow ("legacy"),
-- one inside the migration window and one before the cutoff
insert into public.expenses (category, description, amount_halalas, payment_method, date_key, created_by, created_by_name,
  idempotency_key, business_id, approval_status)
values ('maintenance', 'P3C legacy repair in window', 4000, 'bank_transfer', (tests.cutoff() + 2)::text, tests.w(1), 'Owner', 'p3c-legacy-in', tests.biz(), 'legacy'),
       ('maintenance', 'P3C legacy repair before cutoff', 900, 'bank_transfer', (tests.cutoff() - 1)::text, tests.w(1), 'Owner', 'p3c-legacy-old', tests.biz(), 'legacy');

-- ================================================================ A. activation gate
select tests.as_user(tests.w(2));
select public.open_shift(10000);
select public.finalize_sale('[{"menu_id":"f7000000-0000-4000-8000-000000000001","quantity":1}]', '[{"method":"cash","amount_halalas":2300}]', 0, 'p3c-sale-0001');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_save_entity_settings(tests.entity(), 'registered', 'monthly', tests.cutoff());
select public.ledger_retry_events(tests.biz());
reset role;
select is((select status || ': ' || last_error from public.posting_events where source_type = 'order' and source_id = tests.order_by_key('p3c-sale-0001')),
  'blocked: Live posting is not activated for this legal entity', 'AC1 with the entity configured but not activated, the sale waits (blocked), nothing is lost');
select is((select count(*)::int from public.journal_entries where legal_entity_id = tests.entity()), 0, 'AC2 no journal entry exists before activation');

select tests.as_user(tests.w(3));
select is((public.ledger_cutoff_report(tests.biz(), tests.cutoff(), tests.today())->>'not_queued')::int, 1,
  'LE1 the cutoff report finds the legacy expense of the migration window that nothing has queued');
select ok(exists (select 1 from jsonb_array_elements(public.ledger_cutoff_report(tests.biz(), tests.cutoff(), tests.today())->'missing') m
  where m->>'source' = 'expense' and (m->>'id')::uuid = tests.exp('p3c-legacy-in')), 'LE2 ...and lists it by id, amount and date');
reset role;

select tests.as_user(tests.w(6));
select ok(tests.error_of(format('select public.ledger_activate_entity(%L)', tests.entity())) like 'The ledger cannot be activated yet:%commercial_registration%opening_balances_posted%accountant_verified%',
  'AC3 activation is refused while the setup is incomplete, listing what is missing');
reset role;
select tests.as_user(tests.w(4));
select ok(tests.error_of(format('select public.ledger_verify_activation(%L, %L)', tests.entity(), 'looks fine')) like 'Complete the setup first:%',
  'AC4 the accountant cannot verify an incomplete setup');
reset role;
select tests.as_user(tests.w(2));
select is(tests.error_of(format('update public.legal_entities set ledger_active = true where id = %L', tests.entity())),
  'permission denied for table legal_entities', 'AC5 a client cannot switch the ledger on by writing to the table');
reset role;
select is((select ledger_active from public.legal_entities where id = tests.entity()), false, 'AC6 ...the ledger is still off');

-- configuration (synthetic, clearly fake identifiers; real values come from the owner's documents)
update public.legal_entities set legal_name_ar = 'كيان اختبار', commercial_registration = '0000000000', vat_number = '300000000000003'
where id = tests.entity();
select tests.as_user(tests.w(1));
select public.save_finance_settings(tests.biz(), 5000, 0);
reset role;
update public.group_settings set require_admin_mfa = true where id = 'group';

-- ================================================================ B. opening balance workbook
select tests.as_user(tests.w(1));
select public.create_group_order('P3C Old Group', '0500000009', 'Hotel', 'pickup', null,
  '[{"menu_id":"f7000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3c-grp-old', 0, 'cash', '');
reset role;
select tests.as_user(tests.w(2));
select is(tests.error_of(format('select public.ledger_opening_save_item(%L, %L, 1000, %L)', tests.biz(), 'bank', 'BANK-STMT')),
  'Journal posting permission required', 'OB1 a cashier cannot enter opening balances');
reset role;
select tests.as_user(tests.w(3));
select public.ledger_opening_save_item(tests.biz(), 'bank', 100000, 'Bank statement (synthetic)');
select public.ledger_opening_save_item(tests.biz(), 'cash_safe', 20000, 'Safe count sheet (synthetic)');
select public.ledger_opening_save_item(tests.biz(), 'card_settlement_outstanding', 5000, 'mada slips (synthetic)', '', 0, 'mada');
select public.ledger_opening_save_item(tests.biz(), 'inventory', 8000, 'Stock count (synthetic)');
select public.ledger_opening_save_item(tests.biz(), 'customer_advance', 23000, 'Deposit receipt (synthetic)', '', 3000, null, tests.grp('P3C Old Group'));
select public.ledger_opening_save_item(tests.biz(), 'supplier_balance', 11500, 'Supplier statement (synthetic)', '', 0, null, null, 'f7100000-0000-4000-8000-000000000001');
select public.ledger_opening_save_item(tests.biz(), 'vat_output_payable', 4000, 'VAT return working (synthetic)');
select public.ledger_opening_save_item(tests.biz(), 'owner_capital', 50000, 'Capital records (synthetic)');
select is(tests.error_of(format('select public.ledger_opening_save_item(%L, %L, 500, %L)', tests.biz(), 'bank', '')),
  'new row for relation "opening_balance_items" violates check constraint "opening_balance_items_evidence_reference_check"',
  'OB2 every opening amount needs its evidence');
select is((public.ledger_opening_preview(tests.biz())->>'total_debit')::bigint, 133000::bigint, 'OB3 preview debits 133,000');
select is((public.ledger_opening_preview(tests.biz())->>'total_credit')::bigint, 133000::bigint, 'OB4 preview balances: the difference goes to opening balance equity');
select ok(exists (select 1 from jsonb_array_elements(public.ledger_opening_preview(tests.biz())->'lines') x
  where x->>'code' = '3900' and (x->>'credit')::bigint = 47500), 'OB5 opening balance equity 47,500 (no invented balance; it is the evidenced difference)');
select public.ledger_opening_prepare(tests.biz(), 'p3c-open-0001');
select is(tests.error_of(format('select public.ledger_opening_save_item(%L, %L, 1000, %L)', tests.biz(), 'bank', 'late slip')),
  'The opening balances of this business are already prepared; correct them with an adjustment', 'OB6 prepared opening balances are frozen');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_approve_journal((select id from public.journal_drafts where idempotency_key = 'p3c-open-0001'), 'agreed to evidence');
reset role;
select is(tests.lines_of((select journal_entry_id from public.journal_drafts where idempotency_key = 'p3c-open-0001')),
  '1120 D 20000, 1150 D 100000, 1210 D 5000, 1310 D 8000, 2110 C 11500, 2310 C 3000, 2310 C 1000, 2410 C 20000, 3100 C 50000, 3900 C 47500',
  'OB7 the approved opening entry: VAT payable 4,000 = 3,000 carried on the open advance + 1,000');
select is(tests.sub_balance('2310', tests.grp('P3C Old Group')), -3000::bigint, 'OB8 the advance VAT already declared is kept on its order');

-- ================================================================ C. verification and activation
select tests.as_user(tests.w(4));
select ok(public.ledger_verify_activation(tests.entity(), 'Checked against the synthetic evidence pack') is not null,
  'AC7 with everything configured, the accountant verifies the setup');
reset role;
select tests.as_user(tests.w(6));
select public.ledger_verify_activation(tests.entity(), 'Owner also reviewed');
select is(tests.error_of(format('select public.ledger_activate_entity(%L)', tests.entity())),
  'Activation needs a different person from the accountant who verified the setup', 'AC8 the verifier cannot also activate');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_verify_activation(tests.entity(), 'Re-verified');
reset role;
select tests.as_user(tests.w(6), 'aal1');
select ok(tests.error_of(format('select public.ledger_activate_entity(%L)', tests.entity())) is not null, 'AC9 activation needs the owner''s authenticator (aal2)');
reset role;
select tests.as_user(tests.w(6));
select is((public.ledger_activate_entity(tests.entity())->>'active')::boolean, true, 'AC10 the group owner activates live posting');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('order', tests.order_by_key('p3c-sale-0001'), 'sale')), '1110 D 2300, 2310 C 300, 4110 C 2000',
  'AC11 the sale that waited before activation is now posted');
select is(tests.lines_of(tests.entry_for('expense', tests.exp('p3c-legacy-in'), 'legacy')), '1150 C 4000, 6310 D 4000',
  'LE3 the legacy expense inside the window is posted, not silently excluded');
select is((select count(*)::int from public.posting_events where source_type = 'expense' and source_id = tests.exp('p3c-legacy-old')), 0,
  'LE4 the expense before the cutoff is not posted again (it is inside the opening balances)');
select tests.as_user(tests.w(3));
select is((public.ledger_cutoff_report(tests.biz(), tests.cutoff(), tests.today())->>'not_queued')::int, 0,
  'LE5 after activation nothing in the window is unqueued');
reset role;

-- ================================================================ D. advances across VAT periods; invoice before payment; receivables
select tests.as_user(tests.w(2));
select public.create_group_order('P3C Group V', '0500000001', 'Hotel', 'pickup', null,
  '[{"menu_id":"f7000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3c-grp-v', 50000, 'cash', '');
reset role;
-- the first advance belongs to last month's VAT return (synthetic back-dating before it is posted)
update public.payments set business_date = (tests.cutoff() + 10)::text where group_order_id = tests.grp('P3C Group V') and kind = 'group_deposit';
update public.posting_events set event_date = tests.cutoff() + 10
where source_type = 'payment' and source_id = (select id from public.payments where group_order_id = tests.grp('P3C Group V') and kind = 'group_deposit');
select tests.flush();
select tests.as_user(tests.w(2));
select public.record_group_payment(tests.grp('P3C Group V'), 20000, 'mada', '', 'p3c-grp-v-2');
reset role;
select tests.flush();   -- separate transactions in real use
select tests.as_user(tests.w(2));
select public.complete_group_order(tests.grp('P3C Group V'));
reset role;
select tests.flush();
select is((select string_agg(to_char(e.entry_date, 'YYYY-MM') || ' ' || l.credit_halalas, ', ' order by e.entry_date, l.credit_halalas)
  from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
  where l.account_id = tests.acct('2310') and l.subledger_id = tests.grp('P3C Group V')),
  to_char(tests.cutoff(), 'YYYY-MM') || ' 6522, ' || to_char(tests.today(), 'YYYY-MM') || ' 2609, ' || to_char(tests.today(), 'YYYY-MM') || ' 6521',
  'AV1 VAT on each advance is in the VAT period it was received; completion adds only the rest');
select is(-tests.sub_balance('2310', tests.grp('P3C Group V')), 15652::bigint, 'AV2 total VAT on the order is its VAT exactly once');
select is(tests.sub_balance('2410', tests.grp('P3C Group V')), 0::bigint, 'AV3 no advance left after completion');

select tests.as_user(tests.w(2));
select public.create_group_order('P3C Group I', '0500000002', 'Hotel', 'pickup', null,
  '[{"menu_id":"f7000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3c-grp-i', 0, 'cash', '');
select public.complete_group_order(tests.grp('P3C Group I'));
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('group_order', tests.grp('P3C Group I'), 'completed')), '1230 D 120000, 2310 C 15652, 4120 C 104348',
  'IB1 delivered and invoiced before any payment: full VAT at completion, the whole amount is receivable');
select tests.as_user(tests.w(3));
select ok(exists (select 1 from jsonb_array_elements(public.ledger_subledger(tests.entity(), 'receivables', tests.today())->'rows') r
  where (r->>'subledger_id')::uuid = tests.grp('P3C Group I') and (r->>'balance')::bigint = 120000), 'RV1 the receivables report shows the 120,000 outstanding');
reset role;
select tests.as_user(tests.w(2));
select public.record_group_payment(tests.grp('P3C Group I'), 120000, 'mada', '', 'p3c-grp-i-pay');
reset role;
select tests.flush();
select is(tests.lines_of(tests.payment_entry('p3c-grp-i-pay')), '1210 D 120000, 1230 C 120000', 'IB2 the later payment clears the receivable: no VAT, no revenue again');

-- ================================================================ E. partial refunds (cumulative rounding) and cancellation
select tests.as_user(tests.w(2));
select public.create_refund(tests.order_by_key('p3c-sale-0001'), 700, 'quality', 'part 1', 'cash', 'p3c-ref-1');
select public.create_refund(tests.order_by_key('p3c-sale-0001'), 800, 'quality', 'part 2', 'cash', 'p3c-ref-2');
select public.create_refund(tests.order_by_key('p3c-sale-0001'), 800, 'quality', 'part 3', 'cash', 'p3c-ref-3');
reset role;
select tests.as_user(tests.w(1));
select public.approve_refund((select id from public.refunds where idempotency_key = 'p3c-ref-1'), null);
select public.approve_refund((select id from public.refunds where idempotency_key = 'p3c-ref-2'), null);
select public.approve_refund((select id from public.refunds where idempotency_key = 'p3c-ref-3'), null);
reset role;
select tests.flush();
select is(tests.sub_balance('2310', tests.order_by_key('p3c-sale-0001')), 0::bigint, 'RF1 three partial refunds (700+800+800) reverse exactly the 300 VAT, no rounding residue');
select is((select coalesce(sum(l.credit_halalas - l.debit_halalas), 0)::bigint from public.journal_lines l join public.ledger_accounts a on a.id = l.account_id
  where l.subledger_id = tests.order_by_key('p3c-sale-0001') and a.class = 'revenue'), 0::bigint, 'RF2 ...and exactly the 2,000 revenue');

select tests.as_user(tests.w(2));
select public.create_group_order('P3C Group C', '0500000003', 'Hotel', 'pickup', null,
  '[{"menu_id":"f7000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3c-grp-c', 30000, 'cash', '');
select public.create_group_refund(tests.grp('P3C Group C'), 30000, 'customer_cancelled', 'trip cancelled', 'cash', 'p3c-grp-c-ref');
reset role;
select tests.as_user(tests.w(1));
select public.approve_refund((select id from public.refunds where idempotency_key = 'p3c-grp-c-ref'), null);
select public.cancel_group_order(tests.grp('P3C Group C'), 'customer cancelled the trip');
reset role;
select tests.flush();
select is(tests.sub_balance('2410', tests.grp('P3C Group C')) + tests.sub_balance('2310', tests.grp('P3C Group C')), 0::bigint,
  'CN1 a cancelled order with its advance refunded leaves no advance and no VAT');
select is((select count(*)::int from public.journal_lines l join public.ledger_accounts a on a.id = l.account_id
  where l.subledger_id = tests.grp('P3C Group C') and a.class = 'revenue'), 0, 'CN2 a cancellation never creates revenue');

-- ================================================================ F. suppliers: credit notes and purchases paid from the drawer
select tests.as_user(tests.w(1));
select public.create_purchase('f7100000-0000-4000-8000-000000000001',
  '[{"inventory_id":"f7200000-0000-4000-8000-000000000001","quantity":10,"unit_cost_halalas":1000},
    {"inventory_id":"f7200000-0000-4000-8000-000000000002","quantity":5,"unit_cost_halalas":0}]', 1500, 'SUP-P3C-1', '', 0, null, 'p3c-pur-1');
reset role;
select tests.as_user(tests.w(2));
select is(tests.error_of(format('select public.record_supplier_credit_note(%L, %L, %L, 2300, 300, %L, %L, %L)', 'f7100000-0000-4000-8000-000000000001',
  (select id from public.purchases where idempotency_key = 'p3c-pur-1'), tests.today(), 'CN-1', 'damaged', 'p3c-scn-1')),
  'Purchasing or expense permission required', 'SC1 a cashier cannot record a supplier credit note');
reset role;
select tests.as_user(tests.w(1));
select public.record_supplier_credit_note('f7100000-0000-4000-8000-000000000001', (select id from public.purchases where idempotency_key = 'p3c-pur-1'),
  tests.today(), 2300, 300, 'CN-1', 'two bags damaged', 'p3c-scn-1');
select is(tests.error_of(format('select public.record_supplier_credit_note(%L, %L, %L, 2000, 1300, %L, %L, %L)', 'f7100000-0000-4000-8000-000000000001',
  (select id from public.purchases where idempotency_key = 'p3c-pur-1'), tests.today(), 'CN-2', 'more', 'p3c-scn-2')),
  'Credit notes would exceed the VAT of the purchase', 'SC2 credit notes never exceed the purchase or its VAT');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('supplier_credit', (select id from public.supplier_credit_notes where idempotency_key = 'p3c-scn-1'), 'recorded')),
  '1310 C 2000, 1410 C 300, 2110 D 2300', 'SC3 a credit note reduces what is owed, the stock value and the input VAT');

select tests.as_user(tests.w(1));
select is(tests.error_of(format('select public.pay_supplier_from_drawer(%L, 2000, %L, %L)', (select id from public.purchases where idempotency_key = 'p3c-pur-1'),
  'slip', 'p3c-dp-0')), 'Open a shift before paying from the drawer', 'DP1 drawer payments need the payer''s open shift');
select public.open_shift(10000);
select is(tests.error_of(format('select public.pay_supplier_from_drawer(%L, 6000, %L, %L)', (select id from public.purchases where idempotency_key = 'p3c-pur-1'),
  'slip', 'p3c-dp-1')), 'Above the drawer spending limit (5000 halalas); pay it another way', 'DP2 the drawer spending limit applies');
select public.pay_supplier_from_drawer((select id from public.purchases where idempotency_key = 'p3c-pur-1'), 2000, 'cash slip 7', 'p3c-dp-2');
reset role;
select tests.flush();
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'supplier_payment'
  and source_id = (select id from public.supplier_payments where idempotency_key = 'p3c-dp-2'))), '1110 C 2000, 2110 D 2000',
  'DP3 a purchase paid from the drawer leaves the drawer (1110), not the bank');
select is((select cash_expenses from public.shift_cash_breakdown((select id from public.shifts where cashier_id = tests.w(1) and status = 'open'))), 2000,
  'DP4 ...and the shift''s expected cash is 2,000 lower');

-- ================================================================ G. rejected drawer expense
select tests.as_user(tests.w(1));
select public.record_market_expense('gas', 'P3C gas', 3000, 'cash', public.business_date_key(), 0, '', '', 'p3c-exp-1',
  (select id from public.shifts where cashier_id = tests.w(1) and status = 'open'));
reset role;
select tests.flush();
select set_config('tests.drawer_before', tests.balance('1110')::text, true);
select tests.as_user(tests.w(4));
select public.decide_expense(tests.exp('p3c-exp-1'), false, 'personal purchase');
reset role;
select tests.flush();
select is(tests.balance('1110'), current_setting('tests.drawer_before')::bigint, 'RE1 rejecting a drawer expense does not change the drawer: the cash really left');
select is(tests.lines_of(tests.entry_for('expense', tests.exp('p3c-exp-1'), 'rejected')), '6220 C 3000, 6920 D 3000', 'RE2 it moves to expenses under review');
select is((select cash_expenses from public.shift_cash_breakdown((select id from public.shifts where cashier_id = tests.w(1) and status = 'open'))), 5000,
  'RE3 the shift still expects the cash to be gone (2,000 + 3,000)');

-- ================================================================ H. interrupted transactions, duplicates, out-of-order events
select tests.as_user(tests.w(2));
select ok(tests.error_of($sql$do $$ begin
  perform public.finalize_sale('[{"menu_id":"f7000000-0000-4000-8000-000000000001","quantity":1}]', '[{"method":"cash","amount_halalas":2300}]', 0, 'p3c-sale-cut');
  raise exception 'power cut'; end $$$sql$) = 'power cut', 'IT1 a sale interrupted before commit fails as a whole');
reset role;
select is((select count(*)::int from public.orders where idempotency_key = 'p3c-sale-cut') + (select count(*)::int from public.posting_events e
  where e.source_type = 'order' and not exists (select 1 from public.orders o where o.id = e.source_id)), 0,
  'IT2 ...leaving neither a sale nor an orphan posting event');
select public.ledger_enqueue(tests.biz(), 'order', tests.order_by_key('p3c-sale-0001'), 'sale', tests.today());
select is((select count(*)::int from public.posting_events where source_type = 'order' and source_id = tests.order_by_key('p3c-sale-0001')), 1,
  'DU1 queuing the same event twice keeps one event');

select tests.as_user(tests.w(2));
select public.create_group_order('P3C Group O', '0500000004', 'Hotel', 'pickup', null,
  '[{"menu_id":"f7000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3c-grp-o', 0, 'cash', '');
select public.complete_group_order(tests.grp('P3C Group O'));
select public.record_group_payment(tests.grp('P3C Group O'), 120000, 'mada', '', 'p3c-grp-o-pay');
reset role;
select is(public.ledger_process_event((select id from public.posting_events where source_type = 'payment'
  and source_id = (select id from public.payments where idempotency_key = 'p3c-grp-o-pay'))), 'blocked',
  'OO1 a payment processed before its order''s completion waits (blocked) instead of posting out of order');
select tests.flush();
select is(tests.lines_of(tests.payment_entry('p3c-grp-o-pay')), '1210 D 120000, 1230 C 120000', 'OO2 once the completion posts, the payment posts in order');

-- ================================================================ I. cutoff boundaries and zero-cost stock
select tests.as_user(tests.w(1));
select public.record_market_expense('maintenance', 'P3C day before cutoff', 600, 'bank_transfer', (tests.cutoff() - 1)::text, 0, '', '', 'p3c-exp-b0');
select public.record_market_expense('maintenance', 'P3C on cutoff day', 700, 'bank_transfer', tests.cutoff()::text, 0, '', '', 'p3c-exp-b1');
reset role;
update public.expenses set evidence_path = tests.biz() || '/' || id || '/r.jpg' where idempotency_key in ('p3c-exp-b0', 'p3c-exp-b1');
select tests.as_user(tests.w(4));
select public.decide_expense(tests.exp('p3c-exp-b0'), true, 'ok');
select public.decide_expense(tests.exp('p3c-exp-b1'), true, 'ok');
reset role;
select tests.flush();
select is((select status from public.posting_events where source_type = 'expense' and source_id = tests.exp('p3c-exp-b0')), 'skipped',
  'CB1 an expense dated the day before the cutoff is skipped (it belongs in the opening balances)');
select is((select entry_date from public.journal_entries where id = tests.entry_for('expense', tests.exp('p3c-exp-b1'), 'approved')), tests.cutoff(),
  'CB2 an expense dated on the cutoff day posts on that day');

update public.inventory set quantity = 5 where id = 'f7200000-0000-4000-8000-000000000002';
select tests.as_user(tests.w(3));
select is((select x->>'warning' from jsonb_array_elements(public.ledger_inventory_valuation(tests.biz(), date_trunc('month', tests.today())::date)->'items') x
  where x->>'name' = 'P3C Free sample'), 'zero_cost', 'ZC1 stock bought at zero cost is listed for review, not silently valued');
select is((select x->>'warning' from jsonb_array_elements(public.ledger_inventory_valuation(tests.biz(), date_trunc('month', tests.today())::date)->'items') x
  where x->>'name' = 'P3C Old spice'), 'no_cost_basis', 'ZC2 stock with no cost history stays uncosted and listed');
reset role;

-- ================================================================ J. explained vs unexplained differences
select tests.as_user(tests.w(4));
select is(tests.error_of(format('select public.ledger_reconcile_account_items(%L, %L, 0, %L)', tests.period(date_trunc('month', tests.today())::date),
  tests.acct('1210'), jsonb_build_array(jsonb_build_object('kind', 'outstanding_settlement', 'amount_halalas', 999999,
  'payment_ids', jsonb_build_array((select id from public.payments where idempotency_key = 'p3c-grp-o-pay')))))),
  'Outstanding settlements must list the card payments (on or before the period end, settled later) that make up the amount',
  'RC1 an outstanding settlement must match real unsettled card payments (no invented amounts)');
select is(tests.error_of(format('select public.ledger_reconcile_account_items(%L, %L, 0, %L)', tests.period(date_trunc('month', tests.today())::date),
  tests.acct('1210'), (select jsonb_build_array(jsonb_build_object('kind', 'outstanding_settlement', 'amount_halalas', sum((p->>'amount')::bigint),
  'payment_ids', jsonb_agg(p->'payment_id'))) from jsonb_array_elements(public.ledger_unsettled_payments(tests.period(date_trunc('month', tests.today())::date), tests.acct('1210'))) p))),
  'Explain the difference of -5000 halalas', 'RC2 what the evidence does not explain (the 5,000 opening card balance) needs an explanation');
select public.ledger_reconcile_account_items(tests.period(date_trunc('month', tests.today())::date), tests.acct('1210'), 0,
  (select jsonb_build_array(jsonb_build_object('kind', 'outstanding_settlement', 'amount_halalas', sum((p->>'amount')::bigint),
  'payment_ids', jsonb_agg(p->'payment_id'))) from jsonb_array_elements(public.ledger_unsettled_payments(tests.period(date_trunc('month', tests.today())::date), tests.acct('1210'))) p),
  'opening card slips not yet traced');
select is((select unexplained_halalas || '/' || explained_halalas from public.account_reconciliations where period_id = tests.period(date_trunc('month', tests.today())::date)
  and account_id = tests.acct('1210')), '5000/260000', 'RC3 explained 260,000 (outstanding card settlements) and unexplained 5,000 are kept apart');
select is(tests.check_ok(tests.period(date_trunc('month', tests.today())::date), 'no_unexplained_differences'), false,
  'RC4 an unexplained difference blocks the period close, even with a written explanation');
reset role;
select tests.as_user(tests.w(1));
select public.record_settlement_report('terminal', (tests.cutoff() - 1)::text, 'mada', 'POS-OLD', 5000, 0, 50, 4950, 'HALA-OLD', tests.today()::text, '', 'p3c-set-old');
reset role;
select tests.flush();
select tests.as_user(tests.w(4));
select public.ledger_reconcile_account_items(tests.period(date_trunc('month', tests.today())::date), tests.acct('1210'), 0,
  (select jsonb_build_array(jsonb_build_object('kind', 'outstanding_settlement', 'amount_halalas', sum((p->>'amount')::bigint),
  'payment_ids', jsonb_agg(p->'payment_id'))) from jsonb_array_elements(public.ledger_unsettled_payments(tests.period(date_trunc('month', tests.today())::date), tests.acct('1210'))) p));
select is(tests.check_ok(tests.period(date_trunc('month', tests.today())::date), 'no_unexplained_differences'), true,
  'RC5 once the opening card balance is settled, only evidenced outstanding settlements remain: nothing is unexplained');
reset role;

-- ================================================================ K. owner transactions
select tests.as_user(tests.w(2));
select is(tests.error_of(format('select public.record_owner_transaction(%L, %L, %L, 100000, %L, %L, %L, %L, null, 0, %L, null, %L)', tests.biz(),
  'capital_contribution', 'Owner', 'bank', tests.today(), 'capital', 'TRANSFER-1', '', 'p3c-own-0')), 'Journal posting permission required',
  'OT1 a cashier cannot record owner transactions');
reset role;
select tests.as_user(tests.w(4));
select public.record_owner_transaction(tests.biz(), 'capital_contribution', 'Synthetic Owner', 100000, 'bank', tests.today(), 'Capital paid in', 'Bank transfer ref (synthetic)',
  null, 0, '', null, 'p3c-own-1');
select is(tests.error_of(format('select public.decide_owner_transaction(%L, true, %L)', (select id from public.owner_transactions where idempotency_key = 'p3c-own-1'), 'ok')),
  'An owner transaction must be approved by someone other than the person who recorded it', 'OT2 the recorder cannot approve it');
select public.record_owner_transaction(tests.biz(), 'loan_from_owner', 'Synthetic Owner', 30000, 'safe', tests.today(), 'Short-term loan', 'Loan note (synthetic)',
  null, 0, '', null, 'p3c-own-2');
select public.record_owner_transaction(tests.biz(), 'drawing', 'Synthetic Owner', 10000, 'bank', tests.today(), 'Owner drawing', 'Transfer ref (synthetic)',
  null, 0, '', null, 'p3c-own-3');
select public.record_owner_transaction(tests.biz(), 'reimbursement', 'Synthetic Owner', 1150, 'safe', tests.today(), 'Cleaning bought by the owner', 'Receipt (synthetic)',
  'cleaning', 150, 'TI-123', null, 'p3c-own-4');
select is(tests.check_ok(tests.period(date_trunc('month', tests.today())::date), 'owner_transactions_decided'), false,
  'OT3 undecided owner transactions block the period close');
reset role;
select is((select count(*)::int from public.posting_events where source_type = 'owner_transaction'), 0, 'OT4 nothing posts before approval');
select tests.as_user(tests.w(5));
select public.decide_owner_transaction(id, true, 'matches the bank statement') from public.owner_transactions where idempotency_key in ('p3c-own-1', 'p3c-own-2', 'p3c-own-3', 'p3c-own-4');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('owner_transaction', (select id from public.owner_transactions where idempotency_key = 'p3c-own-1'), 'approved')),
  '1150 D 100000, 3100 C 100000', 'OT5 capital contribution: bank up, owner capital up');
select is(tests.lines_of(tests.entry_for('owner_transaction', (select id from public.owner_transactions where idempotency_key = 'p3c-own-2'), 'approved')),
  '1120 D 30000, 2630 C 30000', 'OT6 a loan from the owner is a liability (2630), never capital or revenue');
select is(tests.lines_of(tests.entry_for('owner_transaction', (select id from public.owner_transactions where idempotency_key = 'p3c-own-3'), 'approved')),
  '1150 C 10000, 3200 D 10000', 'OT7 a drawing reduces equity, never an expense');
select ok(tests.lines_of(tests.entry_for('owner_transaction', (select id from public.owner_transactions where idempotency_key = 'p3c-own-4'), 'approved'))
  like '1120 C 1150, 1410 D 150, 6% D 1000', 'OT8 a reimbursement is the business expense (with input VAT on a tax invoice) paid back from the safe');
select tests.as_user(tests.w(4));
select is(tests.error_of(format('select public.record_owner_transaction(%L, %L, %L, 40000, %L, %L, %L, %L, null, 0, %L, null, %L)', tests.biz(),
  'loan_repayment', 'Synthetic Owner', 'safe', tests.today(), 'repay', 'note', '', 'p3c-own-5')), 'Repayment is more than the owner loan recorded in the ledger',
  'OT9 a repayment cannot exceed the owner loan in the ledger');
reset role;
select tests.as_user(tests.w(2));
select is(tests.error_of(format('select public.record_cash_transfer(%L, 1000, %L, %L)', 'cash_out', 'to owner', 'owner_drawings')),
  'Money to or from owners is recorded in Finance → Owner transactions, from the safe or the bank', 'OT10 drawer cash cannot go to the owner directly');
reset role;

-- ================================================================ L. concurrency guard and final integrity
select ok(pg_get_functiondef('public.ledger_period_for(uuid,date)'::regprocedure) like '%for share%',
  'CC1 posting holds the period row (FOR SHARE) so a close (FOR UPDATE) cannot interleave');
select is((select count(*)::int from public.posting_events e join public.businesses b on b.id = e.business_id
  where b.legal_entity_id = tests.entity() and e.status in ('pending', 'failed')), 0, 'NL1 no event is pending or failed: every genuine event is posted or explained');
select ok(not exists (select 1 from public.journal_entries e where e.total_halalas <>
  (select sum(credit_halalas) from public.journal_lines where entry_id = e.id)), 'NL2 every entry balances');

select * from finish();
rollback;
