-- Phase 3B general ledger (pgTAP). Synthetic data only; everything is rolled back at the end.
-- Posting runs at commit in real use; here tests.flush() fires the queued postings after each step.

begin;
create extension if not exists pgtap with schema extensions;
select plan(112);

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
create or replace function tests.as_anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role anon';
end $$;
-- Fire the postings queued so far (what COMMIT does in real use).
create or replace function tests.flush() returns void language plpgsql as $$
begin
  execute 'set constraints all immediate';
  execute 'set constraints all deferred';
end $$;
create or replace function tests.w(p_n int) returns uuid language sql as $$
  select ('a5000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
create or replace function tests.biz(p_code text) returns uuid language sql security definer set search_path = public as $$
  select id from public.businesses where code = p_code $$;
create or replace function tests.entity() returns uuid language sql as $$ select 'c5000000-0000-4000-8000-000000000001'::uuid $$;
create or replace function tests.acct(p_code text) returns uuid language sql security definer set search_path = public as $$
  select id from public.ledger_accounts where legal_entity_id = 'c5000000-0000-4000-8000-000000000001' and code = p_code $$;
create or replace function tests.entry_for(p_type text, p_id uuid, p_event text) returns uuid
language sql security definer set search_path = public as $$
  select id from public.journal_entries where source_type = p_type and source_id = p_id and source_event = p_event $$;
-- "1110 D 1500, 2310 C 587, ..." — the lines of an entry, ordered.
create or replace function tests.lines_of(p_entry uuid) returns text language sql security definer set search_path = public as $$
  select string_agg(a.code || case when l.debit_halalas > 0 then ' D ' || l.debit_halalas else ' C ' || l.credit_halalas end,
                    ', ' order by a.code, l.debit_halalas desc, l.credit_halalas desc)
  from public.journal_lines l join public.ledger_accounts a on a.id = l.account_id where l.entry_id = p_entry $$;
create or replace function tests.balance(p_code text) returns bigint language sql security definer set search_path = public as $$
  select coalesce(sum(debit_halalas - credit_halalas), 0) from public.journal_lines where account_id = tests.acct(p_code) $$;
create or replace function tests.event_status(p_type text, p_id uuid) returns text
language sql security definer set search_path = public as $$
  select string_agg(status, ',' order by id) from public.posting_events where source_type = p_type and source_id = p_id $$;
create or replace function tests.order_by_key(p_key text) returns uuid language sql security definer set search_path = public as $$
  select id from public.orders where idempotency_key = p_key $$;
create or replace function tests.group_by_name(p_name text) returns uuid language sql security definer set search_path = public as $$
  select id from public.group_orders where group_name = p_name $$;
create or replace function tests.today() returns date language sql security definer set search_path = public as $$ select public.riyadh_today() $$;
create or replace function tests.prev_month() returns date language sql security definer set search_path = public as $$
  select (date_trunc('month', tests.today()) - interval '1 month')::date $$;
grant execute on all functions in schema tests to anon, authenticated;

-- ---------------------------------------------------------------- isolation
-- Counts below read whole tables. Start from empty transactional tables (this file is rolled back,
-- so nothing is really removed). LOCAL TEST DATABASE ONLY.
truncate public.supplier_payments, public.purchase_items, public.purchases, public.settlement_reports,
  public.payments, public.refunds, public.cash_movements, public.expenses, public.receipts,
  public.orders, public.group_orders, public.daily_summaries, public.shifts, public.posting_events, public.bank_deposits cascade;

-- ---------------------------------------------------------------- synthetic people and data
--  1 restaurant owner  2 cashier  3 restaurant accountant  4 controller A  5 controller B
--  6 laundry accountant
insert into auth.users (id, email, raw_user_meta_data)
select tests.w(n), 'p3b-' || n || '@test.invalid', json_build_object('name', 'P3B User ' || n)::jsonb from generate_series(1, 6) n;
update public.profiles set active = true where id in (select tests.w(n) from generate_series(1, 6) n);
select public.service_grant_membership(tests.w(1), 'KY-RESTAURANT', 'restaurant_owner');
select public.service_grant_membership(tests.w(2), 'KY-RESTAURANT', 'restaurant_cashier');
select public.service_grant_membership(tests.w(3), 'KY-RESTAURANT', 'business_accountant');
insert into public.roles (code, name, scope, business_type) values ('p3b_controller', 'P3B controller', 'business', null);
insert into public.role_permissions (role_id, permission_code)
select id, unnest(array['business.access', 'finance.summary', 'finance.reports', 'finance.journal.post', 'finance.adjustment.approve',
  'finance.period.close', 'finance.payment.reconcile', 'finance.expense.approve', 'finance.investor.manage',
  'finance.distribution.approve']) from public.roles where code = 'p3b_controller';
select public.service_grant_membership(tests.w(4), 'KY-RESTAURANT', 'p3b_controller');
select public.service_grant_membership(tests.w(5), 'KY-RESTAURANT', 'p3b_controller');
select public.service_grant_membership(tests.w(6), 'KY-LAUNDRY', 'business_accountant');

update public.settings set vat_enabled = true, vat_inclusive = true, vat_rate_basis_points = 1500, require_open_shift = false,
  cashier_max_discount_halalas = 0 where id = 'restaurant';
insert into public.menu (id, name, price_halalas) values
  ('f5000000-0000-4000-8000-000000000001', 'P3B plate', 2300),
  ('f5000000-0000-4000-8000-000000000002', 'P3B platter', 4500),
  ('f5000000-0000-4000-8000-000000000003', 'P3B group tray', 120000);
insert into public.suppliers (id, name) values ('f5100000-0000-4000-8000-000000000001', 'P3B Supplier');
insert into public.inventory (id, name, quantity, unit, min_stock) values
  ('f5200000-0000-4000-8000-000000000001', 'P3B Rice', 0, 'kg', 1),
  ('f5200000-0000-4000-8000-000000000002', 'P3B Saffron', 5, 'g', 1);

-- ================================================================ 1. nothing posts until configured
select tests.as_user(tests.w(2));
select public.open_shift(10000);
select public.finalize_sale('[{"menu_id":"f5000000-0000-4000-8000-000000000001","quantity":1}]', '[{"method":"cash","amount_halalas":2300}]', 0, 'p3b-sale-0001');
reset role;
select tests.flush();
select ok(tests.order_by_key('p3b-sale-0001') is not null, 'L1 the sale itself is recorded normally');
select is((select status || ': ' || last_error from public.posting_events where source_type = 'order' and source_id = tests.order_by_key('p3b-sale-0001')),
  'blocked: Legal entity not configured for this business', 'L2 its posting waits in the queue, blocked, with the reason');
select is((select count(*)::int from public.journal_entries), 0, 'L3 live accounting is not active: no journal entry exists');

insert into public.legal_entities (id, name, legal_name_en) values (tests.entity(), 'P3B Synthetic Entity', 'P3B Synthetic Entity (test)');
update public.businesses set legal_entity_id = tests.entity() where code = 'KY-RESTAURANT';
select is((select count(*)::int from public.ledger_accounts where legal_entity_id = tests.entity()),
  (select count(*)::int from public.account_templates), 'C1 a new legal entity gets its own copy of the chart of accounts');
select ok((select count(*) from public.account_templates where code in ('1590', '2120', '2320', '2440', '2610', '2620', '4180', '6995')) = 8,
  'C2 depreciation, accumulated depreciation, accrued expenses, VAT settlement, security deposits, financing and sales returns accounts exist');

select tests.as_user(tests.w(3));
select public.ledger_retry_events(tests.biz('KY-RESTAURANT'));
reset role;
select is(tests.event_status('order', tests.order_by_key('p3b-sale-0001')), 'blocked', 'L4 still blocked without an accounting cutoff date');

select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_save_entity_settings(%L, %L, %L, %L)', tests.entity(), 'registered', 'monthly', tests.prev_month())),
  'Period closing permission required for this legal entity', 'L5 an accountant cannot set the cutoff date');
reset role;
select tests.as_user(tests.w(4));
select is(tests.error_of(format('select public.ledger_save_entity_settings(%L, %L, %L, %L)', tests.entity(), 'registered', 'monthly',
  tests.prev_month() + 3)), 'The accounting cutoff date must be the first day of a month', 'L6 the cutoff is the first day of a month');
select is(tests.error_of(format('select public.ledger_save_entity_settings(%L, %L, %L, %L)', tests.entity(), 'registered', 'monthly', tests.prev_month())),
  null, 'L7 the controller sets VAT status and the cutoff date');
reset role;
-- Phase 3C: live posting also needs activation (accountant verification + owner); the activation
-- workflow itself is tested in 007. Here the test database switches it on directly.
update public.legal_entities set ledger_active = true where id = tests.entity();
select tests.as_user(tests.w(3));
select public.ledger_retry_events(tests.biz('KY-RESTAURANT'));
reset role;
select is(tests.lines_of(tests.entry_for('order', tests.order_by_key('p3b-sale-0001'), 'sale')), '1110 D 2300, 2310 C 300, 4110 C 2000',
  'L8 after configuration a retry posts the waiting sale: cash 2,300 / sales 2,000 / VAT 300');
select is(tests.lines_of(tests.entry_for('shift', (select id from public.shifts where cashier_id = tests.w(2)), 'opened')),
  '1110 D 10000, 1120 C 10000', 'L9 the opening float moves from the safe to the drawer');

-- ================================================================ 2. sales, duplicates
select tests.as_user(tests.w(2));
select public.finalize_sale('[{"menu_id":"f5000000-0000-4000-8000-000000000002","quantity":1}]',
  '[{"method":"cash","amount_halalas":1500},{"method":"mada","amount_halalas":3000}]', 0, 'p3b-sale-0002');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('order', tests.order_by_key('p3b-sale-0002'), 'sale')),
  '1110 D 1500, 1210 D 3000, 2310 C 587, 4110 C 3913', 'P1 split payment: cash and mada clearing; VAT 587 on 4,500');
select ok((select bool_and(subledger_type = 'order' and subledger_id = tests.order_by_key('p3b-sale-0002')) from public.journal_lines
  where entry_id = tests.entry_for('order', tests.order_by_key('p3b-sale-0002'), 'sale')), 'P2 every line keeps the source order as its reference');
select tests.as_user(tests.w(2));
select public.finalize_sale('[{"menu_id":"f5000000-0000-4000-8000-000000000002","quantity":1}]',
  '[{"method":"cash","amount_halalas":1500},{"method":"mada","amount_halalas":3000}]', 0, 'p3b-sale-0002');
reset role;
select tests.flush();
select is((select count(*)::int from public.journal_entries where source_type = 'order'), 2, 'D1 repeating a sale (same key) posts nothing twice');
select tests.as_user(tests.w(4));
select public.ledger_retry_events(tests.biz('KY-RESTAURANT'));
reset role;
select is((select count(*)::int from public.journal_entries where source_type = 'order'), 2, 'D2 retrying the queue posts nothing twice');
select is(public.ledger_post(tests.biz('KY-RESTAURANT'), null, tests.today(), 'automatic', 'order',
  tests.order_by_key('p3b-sale-0002'), 'sale', 'order:' || tests.order_by_key('p3b-sale-0002') || ':sale', 'again',
  '[{"key":"cash.drawer","debit":1},{"key":"sales.pos","credit":1}]'), tests.entry_for('order', tests.order_by_key('p3b-sale-0002'), 'sale'),
  'D3 the posting service returns the existing entry for a repeated idempotency key');
select ok(not exists (select 1 from public.journal_entries e where e.total_halalas <>
  (select sum(credit_halalas) from public.journal_lines where entry_id = e.id)), 'D4 every entry balances');

-- ================================================================ 3. refunds
select tests.as_user(tests.w(2));
select public.create_refund(tests.order_by_key('p3b-sale-0002'), 500, 'quality', 'cold', 'mada', 'p3b-ref-0001');
reset role;
select tests.as_user(tests.w(1));
select public.approve_refund((select id from public.refunds where idempotency_key = 'p3b-ref-0001'), null);
reset role;
select tests.as_user(tests.w(2));
select public.confirm_refund_settlement((select id from public.refunds where idempotency_key = 'p3b-ref-0001'), 'RRN-1');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('refund', (select id from public.refunds where idempotency_key = 'p3b-ref-0001'), 'approved')),
  '2310 D 65, 2420 C 500, 4180 D 435', 'R1 approved refund: sales returns 435 + VAT 65 / refunds payable 500');
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'payment'
  and source_id = (select id from public.payments where refund_id = (select id from public.refunds where idempotency_key = 'p3b-ref-0001')))),
  '1210 C 500, 2420 D 500', 'R2 the payout clears the payable against mada clearing');
-- A refund row forced past the sale (simulating corrupted data) must not post.
insert into public.refunds (original_order_id, refund_number, amount_halalas, reason_code, payment_method, status, created_at,
  vat_amount_halalas, ex_vat_halalas, revenue_reversal, business_date, settlement_status)
values (tests.order_by_key('p3b-sale-0002'), 'RF-P3B-X', 4400, 'other', 'mada', 'pending', public.now_ms(), 574, 3826, true,
  public.business_date_key(), 'none');
update public.refunds set status = 'approved' where refund_number = 'RF-P3B-X';
select tests.flush();
select is((select status || ': ' || last_error from public.posting_events where source_type = 'refund'
  and source_id = (select id from public.refunds where refund_number = 'RF-P3B-X')), 'failed: Refunds exceed the original sale or its VAT',
  'R3 cumulative refunds above the sale or its VAT are refused by the ledger and kept as a failed event');
select is((select count(*)::int from public.journal_entries where source_type = 'refund'), 1, 'R4 ...and nothing was posted for it');

-- ================================================================ 4. group orders: advances, VAT at the tax point, completion
select tests.as_user(tests.w(2));
select public.create_group_order('P3B Group A', '0500000000', 'Hotel', 'pickup', null,
  '[{"menu_id":"f5000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3b-grp-a', 50000, 'cash', '');
reset role;
select tests.flush();
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'payment'
  and source_id = (select id from public.payments where group_order_id = tests.group_by_name('P3B Group A') and kind = 'group_deposit'))),
  '1110 D 50000, 2310 C 6522, 2410 C 43478', 'G1 deposit 50,000: customer advance 43,478 + VAT 6,522 at receipt (tax point)');
select tests.as_user(tests.w(2));
select public.record_group_payment(tests.group_by_name('P3B Group A'), 20000, 'mada', '', 'p3b-grp-a-pay2');
reset role;
select tests.flush();
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'payment'
  and source_id = (select id from public.payments where idempotency_key = 'p3b-grp-a-pay2'))),
  '1210 D 20000, 2310 C 2609, 2410 C 17391', 'G2 second advance 20,000: VAT 2,609 (proportional)');
select tests.as_user(tests.w(2));
select public.complete_group_order(tests.group_by_name('P3B Group A'));
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('group_order', tests.group_by_name('P3B Group A'), 'completed')),
  '1230 D 50000, 2310 C 6521, 2410 D 60869, 4120 C 104348', 'G3 completion: advances released, unpaid 50,000 receivable, revenue 104,348, only the remaining VAT 6,521');
select is((select sum(credit_halalas - debit_halalas)::bigint from public.journal_lines where account_id = tests.acct('2310')
  and subledger_type = 'group_order' and subledger_id = tests.group_by_name('P3B Group A')),
  (select vat_amount_halalas::bigint from public.group_orders where group_name = 'P3B Group A'), 'G4 total VAT on the order equals its VAT exactly once (15,652)');
select tests.as_user(tests.w(2));
select public.record_group_payment(tests.group_by_name('P3B Group A'), 50000, 'mada', '', 'p3b-grp-a-pay3');
reset role;
select tests.flush();
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'payment'
  and source_id = (select id from public.payments where idempotency_key = 'p3b-grp-a-pay3'))),
  '1210 D 50000, 1230 C 50000', 'G5 payment after completion settles the receivable: no revenue, no VAT');
select is((select sum(debit_halalas - credit_halalas)::bigint from public.journal_lines where account_id in (tests.acct('1230'), tests.acct('2410'))
  and subledger_id = tests.group_by_name('P3B Group A')), 0::bigint, 'G6 nothing left in receivables or advances for the order');
select is((select sum(credit_halalas - debit_halalas)::bigint from public.journal_lines where account_id = tests.acct('4120')), 104348::bigint,
  'G7 collecting payments never adds revenue: group revenue is the order''s ex-VAT total once');

-- advance returned before completion
select tests.as_user(tests.w(2));
select public.create_group_order('P3B Group B', '0500000001', 'Hotel', 'pickup', null,
  '[{"menu_id":"f5000000-0000-4000-8000-000000000003","quantity":1}]', 'not_paid', 'p3b-grp-b', 30000, 'cash', '');
select public.create_group_refund(tests.group_by_name('P3B Group B'), 10000, 'customer_cancelled', 'smaller group', 'cash', 'p3b-grp-b-ref');
reset role;
select tests.as_user(tests.w(1));
select public.approve_refund((select id from public.refunds where idempotency_key = 'p3b-grp-b-ref'), null);
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('refund', (select id from public.refunds where idempotency_key = 'p3b-grp-b-ref'), 'approved')),
  '2310 D 1304, 2410 D 8696, 2420 C 10000', 'G8 advance refund: advance and its VAT reversed proportionally (1,304 of 3,913)');
select is((select sum(credit_halalas - debit_halalas)::bigint from public.journal_lines where account_id = tests.acct('2410')
  and subledger_id = tests.group_by_name('P3B Group B')), 17391::bigint, 'G9 the remaining advance (ex-VAT) stays a liability, not revenue');

-- refundable security deposit (not consideration: no VAT, no revenue)
select tests.as_user(tests.w(2));
select public.record_security_deposit(tests.group_by_name('P3B Group B'), 20000, 'cash', '', 'p3b-sec-1');
reset role;
select tests.flush();
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'payment'
  and source_id = (select id from public.payments where idempotency_key = 'p3b-sec-1'))), '1110 D 20000, 2440 C 20000',
  'SD1 a refundable security deposit is a liability with no VAT and no revenue');
select tests.as_user(tests.w(2));
select is(tests.error_of(format('select public.return_security_deposit(%L, 20000, %L, %L, %L)', tests.group_by_name('P3B Group B'), 'mada', 'returned', 'p3b-sec-r0')),
  'Refund approval permission required', 'SD2 a cashier cannot return a security deposit');
reset role;
select tests.as_user(tests.w(1));
select is(tests.error_of(format('select public.return_security_deposit(%L, 25000, %L, %L, %L)', tests.group_by_name('P3B Group B'), 'mada', 'returned', 'p3b-sec-r1')),
  'More than the security deposit held (20000 halalas)', 'SD3 never more than the deposit held');
select public.return_security_deposit(tests.group_by_name('P3B Group B'), 20000, 'mada', 'returned after the event', 'p3b-sec-r2');
reset role;
select tests.flush();
select is(tests.balance('2440'), 0::bigint, 'SD4 returning it clears the liability');
select is((select cash_group_payments from public.shift_cash_breakdown((select id from public.shifts where cashier_id = tests.w(2) and status = 'open'))),
  50000 + 30000 + 20000, 'SD5 cash security deposits count in the drawer''s expected cash');

-- ================================================================ 5. cash transfers, expenses
select tests.as_user(tests.w(2));
select public.record_cash_transfer('cash_out', 5000, 'to the safe', 'safe');
reset role;
select tests.flush();
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'cash_movement')),
  '1110 C 5000, 1120 D 5000', 'CT1 a drawer transfer moves cash between cash accounts only (no revenue or expense)');

select tests.as_user(tests.w(1));
select public.open_shift(0);
select public.record_market_expense('gas', 'P3B gas cylinder', 3000, 'cash', public.business_date_key(), 0, '', 'Gas shop', 'p3b-exp-0001',
  (select id from public.shifts where cashier_id = tests.w(1) and status = 'open'));
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0001'), 'recorded')),
  '1110 C 3000, 6220 D 3000', 'E1 a drawer expense posts immediately (the cash has left)');
select is((select approval_status from public.expenses where idempotency_key = 'p3b-exp-0001'), 'pending', 'E2 ...and waits for approval afterwards');
select tests.as_user(tests.w(1));
select is(tests.error_of(format('select public.decide_expense(%L, true, %L)', (select id from public.expenses where idempotency_key = 'p3b-exp-0001'), 'ok')),
  'An expense must be approved by someone other than the person who recorded it', 'E3 the person who recorded it cannot approve it');
reset role;
select tests.as_user(tests.w(4));
select is(tests.error_of(format('select public.decide_expense(%L, true, %L)', (select id from public.expenses where idempotency_key = 'p3b-exp-0001'), 'ok')),
  'Attach the receipt or invoice before approving', 'E4 approval needs evidence by default');
reset role;
update public.expenses set evidence_path = tests.biz('KY-RESTAURANT') || '/' || id || '/receipt.jpg' where idempotency_key = 'p3b-exp-0001';
select tests.as_user(tests.w(4));
select is(tests.error_of(format('select public.decide_expense(%L, true, %L)', (select id from public.expenses where idempotency_key = 'p3b-exp-0001'), 'ok')),
  null, 'E5 with evidence a different person approves it');
reset role;
select tests.as_user(tests.w(1));
select public.save_finance_settings(tests.biz('KY-RESTAURANT'), 5000, 20000);
select is(tests.error_of(format('select public.record_market_expense(%L, %L, 6000, %L, %L, 0, %L, %L, %L, %L)', 'gas', 'big', 'cash',
  public.business_date_key(), '', '', 'p3b-exp-0002', (select id from public.shifts where cashier_id = tests.w(1) and status = 'open'))),
  'Above the drawer spending limit (5000 halalas); pay it another way and record it for approval', 'E6 the drawer spending limit is enforced');
select is(tests.error_of(format('select public.record_market_expense(%L, %L, 1150, %L, %L, 150, %L, %L, %L)', 'cleaning', 'soap', 'bank_transfer',
  public.business_date_key(), '', '', 'p3b-exp-0003')), 'Input VAT needs the supplier''s tax invoice number', 'E7 input VAT only with a tax invoice');
select public.record_market_expense('electricity', 'P3B electricity bill', 11500, 'bank_transfer', tests.prev_month()::text, 1500,
  'INV-P3B-1', 'Power Co', 'p3b-exp-0004');
reset role;
select tests.flush();
select is(tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0004'), 'approved'), null,
  'E8 a non-drawer expense posts only when approved');
select tests.as_user(tests.w(1));
select is(tests.error_of(format('select public.decide_expense(%L, true, %L)', (select id from public.expenses where idempotency_key = 'p3b-exp-0004'), 'ok')),
  'An expense must be approved by someone other than the person who recorded it', 'E9 nobody approves their own expense');
reset role;
select tests.as_user(tests.w(4));
select public.decide_expense((select id from public.expenses where idempotency_key = 'p3b-exp-0004'), true, 'bill checked');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0004'), 'approved')),
  '1150 C 11500, 1410 D 1500, 6220 D 10000', 'E10 approved bill: expense 10,000 + input VAT 1,500 / bank 11,500, dated on the bill');
select is((select entry_date from public.journal_entries where id = tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0004'), 'approved')),
  tests.prev_month(), 'E11 ...in the month it was incurred');
-- rejected after the money left: reclassified, never deleted
select tests.as_user(tests.w(1));
select public.record_market_expense('transport', 'P3B taxi', 1200, 'cash', public.business_date_key(), 0, '', '', 'p3b-exp-0005',
  (select id from public.shifts where cashier_id = tests.w(1) and status = 'open'));
reset role;
select tests.as_user(tests.w(4));
select public.decide_expense((select id from public.expenses where idempotency_key = 'p3b-exp-0005'), false, 'no receipt, personal trip');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0005'), 'rejected')),
  '6610 C 1200, 6920 D 1200', 'E12 a rejected drawer expense moves to "expenses under review"; the original entry stays');

-- ================================================================ 6. failure and recovery
select tests.as_user(tests.w(1));
select public.record_market_expense('fuel', 'P3B generator fuel', 800, 'cash', public.business_date_key(), 0, '', '', 'p3b-exp-0006',
  (select id from public.shifts where cashier_id = tests.w(1) and status = 'open'));
reset role;
select tests.flush();
select ok((select id from public.expenses where idempotency_key = 'p3b-exp-0006') is not null, 'F1 an expense with an unmapped category is still recorded');
select is((select status || ': ' || last_error from public.posting_events where source_type = 'expense'
  and source_id = (select id from public.expenses where idempotency_key = 'p3b-exp-0006')), 'blocked: Account mapping missing: expense.fuel',
  'F2 its posting is blocked with the reason, durably queued');
select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_set_mapping(%L, null, %L, %L)', tests.entity(), 'expense.fuel', tests.acct('6610'))),
  'Adjustment approval permission required for this legal entity', 'F3 an accountant cannot change account mappings');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_set_mapping(tests.entity(), null, 'expense.fuel', tests.acct('6610'));
select public.ledger_retry_events(tests.biz('KY-RESTAURANT'));
reset role;
select is(tests.lines_of(tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0006'), 'recorded')),
  '1110 C 800, 6610 D 800', 'F4 after the controller maps it, a retry posts it');
select ok((select attempts from public.posting_events where source_type = 'expense'
  and source_id = (select id from public.expenses where idempotency_key = 'p3b-exp-0006')) >= 2, 'F5 attempts are counted');

-- ================================================================ 7. purchases, suppliers, settlements
select tests.as_user(tests.w(1));
select public.create_purchase('f5100000-0000-4000-8000-000000000001',
  '[{"inventory_id":"f5200000-0000-4000-8000-000000000001","quantity":10,"unit_cost_halalas":1000}]', 1500, 'SUP-P3B-1', '', 5000,
  'bank_transfer', 'p3b-pur-0001');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('purchase', (select id from public.purchases where idempotency_key = 'p3b-pur-0001'), 'created')),
  '1310 D 10000, 1410 D 1500, 2110 C 11500', 'PU1 a purchase is stock (and input VAT), never an expense');
select is(tests.lines_of((select journal_entry_id from public.posting_events where source_type = 'supplier_payment')),
  '1150 C 5000, 2110 D 5000', 'PU2 the supplier payment reduces the payable');
select tests.as_user(tests.w(3));
select is((public.ledger_subledger(tests.entity(), 'payables', tests.today())->'rows'->0->>'balance')::bigint, 6500::bigint,
  'PU3 the payables report shows 6,500 still owed to the supplier');
reset role;

select tests.as_user(tests.w(1));
select public.record_settlement_report('terminal', public.business_date_key(), 'mada', 'POS-01', 3000, 0, 24, 2976, 'HALA-1',
  public.business_date_key(), '', 'p3b-set-0001');
select public.record_settlement_report('terminal', public.business_date_key(), 'all', 'POS-02', 1000, 0, 10, 990, 'HALA-2',
  public.business_date_key(), '', 'p3b-set-0002');
reset role;
select tests.flush();
select is(tests.lines_of(tests.entry_for('settlement', (select id from public.settlement_reports where idempotency_key = 'p3b-set-0001'), 'recorded')),
  '1150 D 2976, 1210 C 3000, 6410 D 24', 'T1 Hala/mada settlement: bank 2,976 + fees 24 / mada clearing 3,000 — no revenue');
select is((select status from public.posting_events where source_type = 'settlement'
  and source_id = (select id from public.settlement_reports where idempotency_key = 'p3b-set-0002')), 'blocked',
  'T2 an "all methods" report is not guessed into an account; it waits until split per method');
select tests.as_user(tests.w(4));
select ok(exists (select 1 from jsonb_array_elements(public.ledger_clearing_report(tests.biz('KY-RESTAURANT'), tests.today(), tests.today())->'days') d
  where d->>'method' = 'mada'), 'T3 the clearing report compares system mada takings with the settlement report');
reset role;

-- ================================================================ 8. shift closing
select set_config('tests.counted', ((select expected from public.shift_cash_breakdown((select id from public.shifts
  where cashier_id = tests.w(2) and status = 'open'))) - 50)::text, true);
select tests.as_user(tests.w(2));
select public.close_shift(current_setting('tests.counted')::int, 'short 50');
reset role;
select tests.flush();
select ok(tests.lines_of(tests.entry_for('shift', (select id from public.shifts where cashier_id = tests.w(2)), 'closed')) like '%6910 D 50%',
  'SH1 a 50 shortage is posted to cash short');
select is(tests.balance('1110'), (select sum(b.expected)::bigint from public.shifts sh cross join lateral public.shift_cash_breakdown(sh.id) b
  where sh.status = 'open'), 'SH2 after closing, the drawer account holds exactly the cash expected in drawers still open (the counted cash went to the safe)');

-- ================================================================ 9. manual journals, opening balances, reversals
select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_prepare_journal(%L, %L, %L, %L, %L, %L)', tests.biz('KY-RESTAURANT'), 'manual',
  tests.today(), 'unbalanced', jsonb_build_array(jsonb_build_object('account_id', tests.acct('6990'), 'debit', 100),
  jsonb_build_object('account_id', tests.acct('1120'), 'credit', 90)), 'p3b-jnl-bad')),
  'Journal entry is not balanced (debits 100, credits 90)', 'J1 an unbalanced journal is refused');
select public.ledger_prepare_journal(tests.biz('KY-RESTAURANT'), 'manual', tests.today(), 'P3B petty cash count adjustment',
  jsonb_build_array(jsonb_build_object('account_id', tests.acct('6990'), 'debit', 1000), jsonb_build_object('account_id', tests.acct('1120'), 'credit', 1000)),
  'p3b-jnl-0001');
select is(tests.error_of(format('select public.ledger_approve_journal(%L)', (select id from public.journal_drafts where idempotency_key = 'p3b-jnl-0001'))),
  'Adjustment approval permission required', 'J2 an accountant cannot approve journals');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_prepare_journal(tests.biz('KY-RESTAURANT'), 'manual', tests.today(), 'P3B controller own journal',
  jsonb_build_array(jsonb_build_object('account_id', tests.acct('6990'), 'debit', 10), jsonb_build_object('account_id', tests.acct('1120'), 'credit', 10)),
  'p3b-jnl-own');
select is(tests.error_of(format('select public.ledger_approve_journal(%L)', (select id from public.journal_drafts where idempotency_key = 'p3b-jnl-own'))),
  'A journal must be approved by someone other than the person who prepared it', 'J3 nobody approves their own journal');
select is(tests.error_of(format('select public.ledger_approve_journal(%L)', (select id from public.journal_drafts where idempotency_key = 'p3b-jnl-0001'))),
  null, 'J4 an independent controller approves and posts it');
reset role;
select is(tests.error_of(format('update public.journal_entries set description = %L where id = %L', 'changed',
  (select journal_entry_id from public.journal_drafts where idempotency_key = 'p3b-jnl-0001'))),
  'Posted journal entries cannot be changed or deleted; post a reversal instead', 'J5 posted entries are immutable (even for the database owner)');
select is(tests.error_of(format('delete from public.journal_lines where entry_id = %L', (select journal_entry_id from public.journal_drafts where idempotency_key = 'p3b-jnl-0001'))),
  'Posted journal entries cannot be changed or deleted; post a reversal instead', 'J6 lines cannot be deleted');
select tests.as_user(tests.w(3));
select public.ledger_prepare_reversal((select journal_entry_id from public.journal_drafts where idempotency_key = 'p3b-jnl-0001'), 'counted again, no difference', 'p3b-rev-0001');
reset role;
select tests.as_user(tests.w(5));
select public.ledger_approve_journal((select id from public.journal_drafts where idempotency_key = 'p3b-rev-0001'), 'agreed');
reset role;
select is((select sum(debit_halalas - credit_halalas)::bigint from public.journal_lines where account_id = tests.acct('6990')), 0::bigint,
  'J7 the approved reversal brings the account back; both entries remain');
select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_prepare_reversal(%L, %L, %L)', (select journal_entry_id from public.journal_drafts where idempotency_key = 'p3b-jnl-0001'),
  'again please', 'p3b-rev-0002')), 'This entry is already reversed or has a reversal waiting for approval', 'J8 an entry is reversed only once');
-- opening balances
select is(tests.error_of(format('select public.ledger_prepare_journal(%L, %L, %L, %L, %L, %L)', tests.biz('KY-RESTAURANT'), 'opening',
  tests.today(), 'opening', jsonb_build_array(jsonb_build_object('account_id', tests.acct('1150'), 'debit', 100000),
  jsonb_build_object('account_id', tests.acct('3900'), 'credit', 100000)), 'p3b-open-bad')),
  'Opening balances are dated on the accounting cutoff date', 'O1 opening balances are dated on the cutoff date');
select public.ledger_prepare_journal(tests.biz('KY-RESTAURANT'), 'opening', tests.prev_month(), 'P3B opening balances (synthetic, accountant verified in real use)',
  jsonb_build_array(jsonb_build_object('account_id', tests.acct('1150'), 'debit', 100000), jsonb_build_object('account_id', tests.acct('3900'), 'credit', 100000)),
  'p3b-open-0001');
select is(tests.error_of(format('select public.ledger_prepare_journal(%L, %L, %L, %L, %L, %L)', tests.biz('KY-RESTAURANT'), 'opening',
  tests.prev_month(), 'second opening', jsonb_build_array(jsonb_build_object('account_id', tests.acct('1150'), 'debit', 1),
  jsonb_build_object('account_id', tests.acct('3900'), 'credit', 1)), 'p3b-open-0002')),
  'Opening balances for this business already exist; correct them with an adjustment', 'O2 only one set of opening balances per business');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_approve_journal((select id from public.journal_drafts where idempotency_key = 'p3b-open-0001'), 'agreed with bank statement');
-- income in the previous month (synthetic) so the investor test has a closed profitable month
select public.ledger_prepare_journal(tests.biz('KY-RESTAURANT'), 'manual', tests.prev_month() + 10, 'P3B other income (synthetic)',
  jsonb_build_array(jsonb_build_object('account_id', tests.acct('1150'), 'debit', 50000), jsonb_build_object('account_id', tests.acct('4920'), 'credit', 50000)),
  'p3b-jnl-inc');
reset role;
select tests.as_user(tests.w(5));
select public.ledger_approve_journal((select id from public.journal_drafts where idempotency_key = 'p3b-jnl-inc'), 'ok');
reset role;
select is((select kind from public.journal_entries where id = (select journal_entry_id from public.journal_drafts where idempotency_key = 'p3b-open-0001')),
  'opening', 'O3 approved opening balances post as an opening entry');

-- ================================================================ 10. inventory valuation and COGS
update public.inventory set quantity = 4 where id = 'f5200000-0000-4000-8000-000000000001';   -- month-end count
select tests.as_user(tests.w(3));
select is(((public.ledger_inventory_valuation(tests.biz('KY-RESTAURANT'), date_trunc('month', tests.today())::date))->>'cogs')::bigint, 6000::bigint,
  'CG1 COGS = inventory in the ledger 10,000 − closing count 4 kg × weighted average 1,000 = 6,000');
select ok(exists (select 1 from jsonb_array_elements((public.ledger_inventory_valuation(tests.biz('KY-RESTAURANT'), date_trunc('month', tests.today())::date))->'items') x
  where x->>'name' = 'P3B Saffron' and x->>'warning' = 'no_cost_basis' and x->>'closing_value' is null),
  'CG2 an item without purchase history stays uncosted and is listed; no cost is invented');
select public.ledger_propose_cogs(tests.biz('KY-RESTAURANT'), date_trunc('month', tests.today())::date, 'p3b-cogs-0001');
reset role;
select tests.as_user(tests.w(4));
select public.ledger_approve_journal((select id from public.journal_drafts where idempotency_key = 'p3b-cogs-0001'), 'count checked');
reset role;
select is(tests.lines_of((select journal_entry_id from public.journal_drafts where idempotency_key = 'p3b-cogs-0001')), '1310 C 6000, 5110 D 6000',
  'CG3 the approved COGS journal moves 6,000 from inventory to cost of sales');
select is((select value_halalas from public.inventory_valuations where inventory_id = 'f5200000-0000-4000-8000-000000000001'), 4000::bigint,
  'CG4 the month-end valuation is kept as next month''s opening');

-- ================================================================ 11. reports
select tests.as_user(tests.w(3));
select ok((public.ledger_trial_balance(tests.entity(), tests.prev_month(), tests.today())->>'total_debit')::bigint
  = (public.ledger_trial_balance(tests.entity(), tests.prev_month(), tests.today())->>'total_credit')::bigint,
  'TB1 the trial balance balances');
select ok((public.ledger_balance_sheet(tests.entity(), tests.today())->>'balanced')::boolean, 'BS1 the balance sheet balances (assets = liabilities + equity + result)');
select is((public.ledger_profit_and_loss(tests.entity(), tests.prev_month(), tests.today())->'summary'->>'net_result')::bigint,
  (select sum(case when a.class = 'revenue' then l.credit_halalas - l.debit_halalas else l.debit_halalas - l.credit_halalas end
             * case when a.class = 'revenue' then 1 else -1 end)::bigint
   from public.journal_lines l join public.ledger_accounts a on a.id = l.account_id join public.journal_entries e on e.id = l.entry_id
   where a.class in ('revenue', 'expense') and e.entry_date between tests.prev_month() and tests.today()),
  'PL1 profit and loss equals revenue minus expenses recomputed from the lines');
select is(public.ledger_profit_and_loss(tests.entity(), tests.prev_month(), tests.today())->>'status', 'preliminary',
  'PL2 open months are labelled preliminary');
select ok((public.ledger_cash_flow(tests.entity(), tests.prev_month(), tests.today())->>'internal_transfers')::bigint > 0
  and (public.ledger_cash_flow(tests.entity(), tests.prev_month(), tests.today())->>'net_change')::bigint
      = (public.ledger_cash_flow(tests.entity(), tests.prev_month(), tests.today())->>'closing_cash')::bigint
      - (public.ledger_cash_flow(tests.entity(), tests.prev_month(), tests.today())->>'opening_cash')::bigint,
  'CF1 cash flow separates internal transfers and reconciles opening to closing cash');
select is((public.ledger_vat_working(tests.entity(), tests.prev_month(), tests.today())->>'output_vat')::bigint, tests.balance('2310') * -1,
  'V1 the VAT working report agrees with the output VAT account');
select is((public.ledger_vat_working(tests.entity(), tests.prev_month(), tests.today())->>'input_vat')::bigint, tests.balance('1410'),
  'V2 ...and with input VAT');
select ok(jsonb_array_length(public.ledger_account_lines(tests.acct('2310'), tests.prev_month(), tests.today())->'lines') > 0
  and (public.ledger_account_lines(tests.acct('2310'), tests.prev_month(), tests.today())->'lines'->0->>'source_label') is not null,
  'DR1 drill-down from an account shows each line with its source document');
select ok((public.ledger_entry_detail(tests.entry_for('order', tests.order_by_key('p3b-sale-0002'), 'sale'))->>'source_label') like 'S-%',
  'DR2 an entry shows its source order number');
reset role;

-- ================================================================ 12. permissions and isolation
select tests.as_user(tests.w(2));
select is((select count(*)::int from public.journal_entries) + (select count(*)::int from public.journal_lines)
  + (select count(*)::int from public.posting_events), 0, 'S1 a cashier sees no ledger, lines or posting queue');
select is(tests.error_of(format('select public.ledger_trial_balance(%L, %L, %L)', tests.entity(), tests.prev_month(), tests.today())),
  'Financial report access required', 'S2 a cashier cannot run financial reports');
select ok(tests.error_of(format('insert into public.journal_entries (legal_entity_id, business_id, entry_number, entry_date, period_id, kind, idempotency_key, total_halalas) values (%L, %L, %L, %L, %L, %L, %L, 1)',
  tests.entity(), tests.biz('KY-RESTAURANT'), 'X', tests.today(), gen_random_uuid(), 'manual', 'p3b-hack-1')) like 'permission denied%',
  'S3 nobody writes the ledger directly');
reset role;
select tests.as_user(tests.w(6));
select is(tests.error_of(format('select public.ledger_trial_balance(%L, %L, %L)', tests.entity(), tests.prev_month(), tests.today())),
  'Financial report access required', 'S4 a laundry accountant cannot read the restaurant''s ledger');
select is((select count(*)::int from public.journal_lines) + (select count(*)::int from public.ledger_accounts), 0,
  'S5 ...and sees none of its lines or accounts');
reset role;
select tests.as_anon();
select ok(tests.error_of(format('select public.ledger_dashboard(%L)', tests.entity())) like 'permission denied%', 'S6 anonymous callers have no access');
reset role;
select ok(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
  and (p.proname like 'ledger%' or p.proname like 'finance_%') and has_function_privilege('anon', p.oid, 'execute')),
  'S7 no ledger function is executable by anon');
select ok(not has_table_privilege('authenticated', 'public.posting_events', 'insert')
  and not has_table_privilege('authenticated', 'public.journal_lines', 'insert')
  and not has_table_privilege('authenticated', 'public.journal_drafts', 'update'), 'S8 queue, lines and drafts are not client-writable');

-- ================================================================ 13. reconciliation and period closing
select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_close_period(%L)', (select id from public.accounting_periods where legal_entity_id = tests.entity()
  and period_start = tests.prev_month()))), 'Period closing permission required for this legal entity', 'PC1 an accountant cannot close a period');
reset role;
select tests.as_user(tests.w(1));
select public.record_market_expense('maintenance', 'P3B pending repair', 2000, 'bank_transfer', (tests.prev_month() + 5)::text, 0, '', '', 'p3b-exp-0007');
reset role;
select tests.as_user(tests.w(4));
select ok(tests.error_of(format('select public.ledger_close_period(%L)', (select id from public.accounting_periods where legal_entity_id = tests.entity()
  and period_start = tests.prev_month()))) like 'The period cannot be closed yet:%expenses_decided (1)%accounts_reconciled (1)%',
  'PC2 closing is refused while an expense is undecided and the bank is not reconciled');
select public.decide_expense((select id from public.expenses where idempotency_key = 'p3b-exp-0007'), false, 'duplicate invoice');
select is(tests.error_of(format('select public.ledger_reconcile_account(%L, %L, %s)', (select id from public.accounting_periods where legal_entity_id = tests.entity()
  and period_start = tests.prev_month()), tests.acct('1150'), 0)), 'Explain the difference of -138500 halalas',
  'RC1 a reconciliation difference must be explained');
select public.ledger_reconcile_account((select id from public.accounting_periods where legal_entity_id = tests.entity() and period_start = tests.prev_month()),
  tests.acct('1150'), 138500, null);
select is(tests.error_of(format('select public.ledger_close_period(%L)', (select id from public.accounting_periods where legal_entity_id = tests.entity()
  and period_start = tests.prev_month()))), null, 'PC3 with everything decided and reconciled, the controller closes the month');
reset role;
select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_prepare_journal(%L, %L, %L, %L, %L, %L)', tests.biz('KY-RESTAURANT'), 'manual',
  tests.prev_month() + 20, 'late', jsonb_build_array(jsonb_build_object('account_id', tests.acct('6990'), 'debit', 5),
  jsonb_build_object('account_id', tests.acct('1120'), 'credit', 5)), 'p3b-jnl-late')),
  'That accounting period is closed', 'PC4 no manual journal into a closed month');
reset role;
select tests.as_user(tests.w(1));
select public.record_market_expense('maintenance', 'P3B late invoice', 700, 'bank_transfer', (tests.prev_month() + 7)::text, 0, '', '', 'p3b-exp-0008');
reset role;
select tests.as_user(tests.w(4));
select public.decide_expense((select id from public.expenses where idempotency_key = 'p3b-exp-0008'), true, 'ok');
reset role;
select tests.flush();
select is((select entry_date::text || ' from ' || source_date::text from public.journal_entries
  where id = tests.entry_for('expense', (select id from public.expenses where idempotency_key = 'p3b-exp-0008'), 'approved')),
  tests.today()::text || ' from ' || (tests.prev_month() + 7)::text, 'PC5 a late automatic item posts in the open month and keeps its original date');
select is(public.ledger_profit_and_loss(tests.entity(), tests.prev_month(), (tests.prev_month() + interval '1 month' - interval '1 day')::date)->>'status',
  'reconciled', 'PC6 a closed month''s figures are labelled reconciled');

-- investors: closed months only, independent approval, payable not payment
select tests.as_user(tests.w(4));
select public.save_investor_agreement(null, tests.biz('KY-RESTAURANT'), 'P3B Synthetic Investor', 1000, null, null, null, 'DOC-TEST', 'active', '');
select is(tests.error_of(format('select public.propose_distribution(%L, %L, %L)', (select id from public.investor_agreements where investor_name = 'P3B Synthetic Investor'),
  date_trunc('month', tests.today())::date, tests.today())), 'Distributions use closed, reconciled months only',
  'IN1 no distribution from open months');
select public.propose_distribution((select id from public.investor_agreements where investor_name = 'P3B Synthetic Investor'), tests.prev_month(),
  (tests.prev_month() + interval '1 month' - interval '1 day')::date);
select is((select amount_halalas from public.distribution_proposals), 4000::bigint, 'IN2 proposal = 10% (entered on the agreement) of the closed month''s profit 40,000');
select is(tests.error_of(format('select public.decide_distribution(%L, true)', (select id from public.distribution_proposals))),
  'A distribution must be approved by someone other than the proposer', 'IN3 the proposer cannot approve it');
reset role;
select tests.as_user(tests.w(5));
select public.decide_distribution((select id from public.distribution_proposals), true, 'approved');
reset role;
select is(tests.balance('2510'), -4000::bigint, 'IN4 approval creates a payable to the investor; no money moves');

-- reopening needs a second person
select tests.as_user(tests.w(4));
select public.ledger_request_reopen((select id from public.accounting_periods where legal_entity_id = tests.entity() and period_start = tests.prev_month()),
  'bank charge found after closing');
select is(tests.error_of(format('select public.ledger_decide_reopen(%L, true)', (select id from public.period_reopen_requests))),
  'Reopening must be approved by someone other than the requester', 'PC7 the requester cannot approve reopening');
reset role;
select tests.as_user(tests.w(5));
select public.ledger_decide_reopen((select id from public.period_reopen_requests), true, 'agreed');
reset role;
select is((select status from public.accounting_periods where legal_entity_id = tests.entity() and period_start = tests.prev_month()), 'open',
  'PC8 an independent controller reopens it; both decisions are logged');
select is((select count(*)::int from public.audit_logs where action in ('PERIOD_CLOSED', 'PERIOD_REOPEN_REQUESTED', 'PERIOD_REOPENED')), 3,
  'PC9 closing and reopening are in the activity log');

-- ================================================================ 14. history queue (dry runs)
select tests.as_user(tests.w(3));
select is(tests.error_of(format('select public.ledger_enqueue_history(%L, %L)', tests.biz('KY-RESTAURANT'), tests.prev_month())),
  'Journal posting and period closing permissions are both required', 'H1 queuing history needs both journal and period permissions');
reset role;
select tests.as_user(tests.w(4));
select is(public.ledger_enqueue_history(tests.biz('KY-RESTAURANT'), tests.prev_month()), 0, 'H2 re-queuing history is idempotent (nothing new)');
reset role;
select ok(tests.entry_for('order', tests.order_by_key('p3b-sale-0002'), 'sale') is not null
  and (select count(*) from public.journal_entries where source_type = 'order') = 2, 'H3 ...and posts nothing twice');

-- ================================================================ 15. what the finance screens may list
select tests.as_user(tests.w(3));
select ok(public.ledger_my_entities()->'entities' @> jsonb_build_array(jsonb_build_object('id', tests.entity())),
  'M1 the restaurant accountant is offered the restaurant''s legal entity');
reset role;
select tests.as_user(tests.w(6));
select ok(not (public.ledger_my_entities()->'entities' @> jsonb_build_array(jsonb_build_object('id', tests.entity()))),
  'M2 the laundry accountant is not offered it');
reset role;

select * from finish();
rollback;
