-- Phase 1B financial-integrity tests (pgTAP). Synthetic data only.
-- Run locally with:  npx supabase test db
-- Actions run as a signed-in user through tests.try_exec() (errors are swallowed);
-- each check reads the resulting state as the database owner.

begin;
create extension if not exists pgtap with schema extensions;
select plan(78);

create schema if not exists tests;
grant usage on schema tests to anon, authenticated;

create or replace function tests.try_exec(p_sql text) returns boolean
language plpgsql as $$
begin
  execute p_sql;
  return true;
exception when others then
  raise notice 'try_exec rejected: %', sqlerrm;
  return false;
end $$;
grant execute on function tests.try_exec(text) to anon, authenticated;

create or replace function tests.as_user(p_uid uuid, p_aal text default 'aal1') returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function tests.as_anon() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role anon';
end $$;
grant execute on function tests.as_user(uuid, text) to anon, authenticated;
grant execute on function tests.as_anon() to anon, authenticated;

-- shorthand ids
create or replace function tests.owner() returns uuid language sql as $$ select 'a1000000-0000-4000-8000-000000000001'::uuid $$;
create or replace function tests.cashier() returns uuid language sql as $$ select 'a1000000-0000-4000-8000-000000000002'::uuid $$;
create or replace function tests.order_id(p_key text) returns uuid language sql as $$
  select id from public.orders where idempotency_key = p_key $$;
create or replace function tests.group_id(p_name text) returns uuid language sql as $$
  select id from public.group_orders where group_name = p_name $$;
create or replace function tests.refund_id(p_key text) returns uuid language sql as $$
  select id from public.refunds where idempotency_key = p_key $$;
create or replace function tests.today() returns text language sql as $$ select public.business_date_key() $$;
grant execute on all functions in schema tests to anon, authenticated;

-- ---------------------------------------------------------------- isolation
-- Several checks read whole-day totals. Start from empty transactional tables so data left by
-- other local suites cannot change them. This whole file runs in one transaction that is
-- rolled back at the end, so nothing is really removed. LOCAL TEST DATABASE ONLY.
truncate public.supplier_payments, public.purchase_items, public.purchases, public.settlement_reports,
  public.payments, public.refunds, public.cash_movements, public.expenses, public.receipts,
  public.orders, public.group_orders, public.daily_summaries cascade;
update public.shifts set status = 'closed', closed_at = public.now_ms() where status = 'open';

-- ---------------------------------------------------------------- synthetic data
insert into auth.users (id, email, raw_user_meta_data) values
  ('a1000000-0000-4000-8000-000000000001', 'owner1b@test.invalid',   '{"name":"Owner 1B"}'),
  ('a1000000-0000-4000-8000-000000000002', 'cashier1b@test.invalid', '{"name":"Cashier 1B"}');
update public.profiles set role = 'owner', active = true, inventory_access = true
  where id = 'a1000000-0000-4000-8000-000000000001';
update public.profiles set role = 'cashier', active = true, inventory_access = true
  where id = 'a1000000-0000-4000-8000-000000000002';
-- Phase 2: access comes from business memberships (setup only; assertions unchanged)
select public.service_set_restaurant_role('a1000000-0000-4000-8000-000000000001', 'restaurant_owner');
select public.service_set_restaurant_role('a1000000-0000-4000-8000-000000000002', 'restaurant_cashier');
update public.settings set vat_enabled = true, vat_inclusive = true, vat_rate_basis_points = 1500,
  require_open_shift = true, cashier_max_discount_halalas = 0 where id = 'restaurant';
insert into public.menu (id, name, price_halalas, available) values
  ('b1000000-0000-4000-8000-000000000001', '1B Nasi', 2000, true),
  ('b1000000-0000-4000-8000-000000000002', '1B Teh', 500, true);
insert into public.inventory (id, name, quantity, unit) values
  ('c1000000-0000-4000-8000-000000000001', '1B Rice', 10, 'kg'),
  ('c1000000-0000-4000-8000-000000000002', '1B Oil', 4, 'l');
insert into public.suppliers (id, name) values ('d1000000-0000-4000-8000-000000000001', '1B Supplier');

-- ================================================================ ROUNDING
select is((select vat from public.vat_split(2000, true, true, 1500)), 261, 'V1 VAT inside 20.00 SAR at 15% is 2.61 SAR (integer halalas)');
select is((select ex_vat + vat from public.vat_split(4000, true, true, 1500)), 4000, 'V2 ex-VAT + VAT always equals the total');

-- ================================================================ REFUNDS
select tests.as_user(tests.cashier());
select public.open_shift(10000);
select public.finalize_sale('[{"menu_id":"b1000000-0000-4000-8000-000000000001","quantity":2}]', '[{"method":"cash","amount_halalas":4000}]', 0, 'p1b-sale-cash-1');
select public.finalize_sale('[{"menu_id":"b1000000-0000-4000-8000-000000000002","quantity":1}]', '[{"method":"mada","amount_halalas":500}]', 0, 'p1b-sale-mada-1');
select public.finalize_sale('[{"menu_id":"b1000000-0000-4000-8000-000000000001","quantity":1}]', '[{"method":"cash","amount_halalas":2000}]', 0, 'p1b-sale-cash-2');
-- interrupted sale: payments do not match the total -> nothing is written
select tests.try_exec($$select public.finalize_sale('[{"menu_id":"b1000000-0000-4000-8000-000000000001","quantity":1}]', '[{"method":"cash","amount_halalas":1}]', 0, 'p1b-sale-broken')$$);
reset role;
select is((select count(*)::int from public.orders where idempotency_key = 'p1b-sale-broken'), 0, 'T1 a failed sale leaves no order behind');
select is((select count(*)::int from public.payments where order_id in (select id from public.orders where idempotency_key like 'p1b-sale-%')), 3,
  'T2 one payment row per successful sale, none for the failed one');
select is((select vat_amount_halalas from public.orders where idempotency_key = 'p1b-sale-cash-1'), 522, 'V3 sale VAT is rounded once per order');
select isnt((select shift_id from public.payments where order_id = tests.order_id('p1b-sale-cash-1')), null, 'T3 sale payment is linked to the shift');

-- P1 cashier requests a partial refund
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-1'), 1000, 'quality', 'cold food', 'cash', 'p1b-refund-1')$$);
reset role;
select is((select status from public.refunds where idempotency_key = 'p1b-refund-1'), 'pending', 'P1 cashier refund request waits for the owner');
select matches((select refund_number from public.refunds where idempotency_key = 'p1b-refund-1'), '^CN-\d{4,}$', 'P2 refund gets a sequential credit-note number');
select is((select status from public.orders where idempotency_key = 'p1b-sale-cash-1'), 'completed', 'P3 a pending refund does not change the order');

-- P4 the same request sent twice (retry / network failure) creates one refund
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-1'), 1000, 'quality', 'cold food', 'cash', 'p1b-refund-1')$$);
reset role;
select is((select count(*)::int from public.refunds where original_order_id = tests.order_id('p1b-sale-cash-1')), 1, 'P4 duplicate refund request is ignored');

-- P5 over-refund: 1000 is reserved, so 3500 more is more than the 4000 paid
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-1'), 3500, 'quality', 'too much', 'cash', 'p1b-refund-over')$$);
select tests.try_exec($$select public.approve_refund(tests.refund_id('p1b-refund-1'))$$);
reset role;
select is((select count(*)::int from public.refunds where idempotency_key = 'p1b-refund-over'), 0, 'P5 refunds can never exceed what was paid (pending ones included)');
select is((select status from public.refunds where idempotency_key = 'p1b-refund-1'), 'pending', 'P6 a cashier cannot approve a refund');

-- P7 owner approves: VAT split, refund date, order status, cash paid from the open drawer
select tests.as_user(tests.owner());
select tests.try_exec($$select public.approve_refund(tests.refund_id('p1b-refund-1'))$$);
select tests.try_exec($$select public.approve_refund(tests.refund_id('p1b-refund-1'))$$);  -- repeated approval
reset role;
select is((select status from public.refunds where idempotency_key = 'p1b-refund-1'), 'approved', 'P7 owner can approve a refund');
select is((select vat_amount_halalas || '/' || ex_vat_halalas from public.refunds where idempotency_key = 'p1b-refund-1'), '131/869',
  'P8 refund VAT is proportional (1000 x 522 / 4000, rounded)');
select is((select status from public.orders where idempotency_key = 'p1b-sale-cash-1'), 'partially_refunded', 'P9 partial refund marks the order partially refunded');
select is((select settlement_status from public.refunds where idempotency_key = 'p1b-refund-1'), 'settled', 'P10 cash refund is paid from the requester''s open shift');
select is((select count(*)::int from public.payments where refund_id = tests.refund_id('p1b-refund-1') and direction = 'out'), 1,
  'P11 repeated approval does not pay twice');
select is((select refunds_halalas from public.daily_summaries where id = tests.today()), 1000, 'P12 refund is reported once, on the day it is approved');

-- P13 owner refunds the rest directly: VAT remainder makes the total exact
select tests.as_user(tests.owner());
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-1'), 3000, 'customer_cancelled', 'rest of the order', 'cash', 'p1b-refund-2')$$);
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-1'), 1, 'other', 'one more halala', 'cash', 'p1b-refund-3')$$);
reset role;
select is((select status from public.refunds where idempotency_key = 'p1b-refund-2'), 'approved', 'P13 an owner refund is approved in one step');
select is((select sum(vat_amount_halalas)::int from public.refunds where original_order_id = tests.order_id('p1b-sale-cash-1') and status = 'approved'), 522,
  'P14 VAT of all refunds equals the VAT of the order (no rounding drift)');
select is((select status from public.orders where idempotency_key = 'p1b-sale-cash-1'), 'refunded', 'P15 full refund marks the order refunded');
select is((select count(*)::int from public.refunds where idempotency_key = 'p1b-refund-3'), 0, 'P16 nothing more can be refunded after a full refund');

-- P17 rejection, reasons, method limits
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-mada-1'), 500, 'wrong_item', 'wrong drink', 'mada', 'p1b-refund-mada-1')$$);
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-2'), 500, 'other', 'paid cash', 'mada', 'p1b-refund-wrong-method')$$);
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-2'), 500, 'other', '', 'cash', 'p1b-refund-no-reason')$$);
reset role;
select is((select count(*)::int from public.refunds where idempotency_key in ('p1b-refund-wrong-method', 'p1b-refund-no-reason')), 0,
  'P17 a refund needs a reason and cannot go to a method that was not paid');
select tests.as_user(tests.owner());
select tests.try_exec($$select public.reject_refund(tests.refund_id('p1b-refund-mada-1'), '')$$);
reset role;
select is((select status from public.refunds where idempotency_key = 'p1b-refund-mada-1'), 'pending', 'P18 rejecting needs a reason');
select tests.as_user(tests.owner());
select tests.try_exec($$select public.reject_refund(tests.refund_id('p1b-refund-mada-1'), 'drink was correct')$$);
reset role;
select is((select status || ':' || rejection_reason from public.refunds where idempotency_key = 'p1b-refund-mada-1'), 'rejected:drink was correct',
  'P19 owner can reject with a reason (kept in history)');
select is((select status from public.orders where idempotency_key = 'p1b-sale-mada-1'), 'completed', 'P20 a rejected refund leaves the order unchanged');

-- P21 card refund: not settled until the terminal reference is confirmed
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-mada-1'), 500, 'wrong_item', 'second request', 'mada', 'p1b-refund-mada-2')$$);
reset role;
select tests.as_user(tests.owner());
select tests.try_exec($$select public.approve_refund(tests.refund_id('p1b-refund-mada-2'))$$);
reset role;
select is((select settlement_status from public.refunds where idempotency_key = 'p1b-refund-mada-2'), 'pending_confirmation',
  'P21 an approved card refund stays unsettled until confirmed');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.confirm_refund_settlement(tests.refund_id('p1b-refund-mada-2'), '')$$);
reset role;
select is((select settlement_status from public.refunds where idempotency_key = 'p1b-refund-mada-2'), 'pending_confirmation',
  'P22 confirming a card refund needs the terminal reference');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.confirm_refund_settlement(tests.refund_id('p1b-refund-mada-2'), 'HALA-RF-778')$$);
select tests.try_exec($$select public.confirm_refund_settlement(tests.refund_id('p1b-refund-mada-2'), 'HALA-RF-778')$$);
reset role;
select is((select count(*)::int from public.payments where refund_id = tests.refund_id('p1b-refund-mada-2') and transaction_reference = 'HALA-RF-778'), 1,
  'P23 confirmed card refund is recorded once with its reference');

-- P24 anonymous callers and direct writes are refused
select tests.as_anon();
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-2'), 100, 'other', 'anon', 'cash', 'p1b-refund-anon')$$);
reset role;
select tests.as_user(tests.owner());
select tests.try_exec($$update public.refunds set amount_halalas = 1 where idempotency_key = 'p1b-refund-2'$$);
reset role;
select is((select count(*)::int from public.refunds where idempotency_key = 'p1b-refund-anon'), 0, 'P24 anonymous visitors cannot request refunds');
select is((select amount_halalas from public.refunds where idempotency_key = 'p1b-refund-2'), 3000, 'P25 refunds cannot be edited directly, even by the owner');

-- Historical: a legacy refund (old random number, no VAT data) can still be approved
insert into public.refunds (original_order_id, refund_number, amount_halalas, status, created_at, reason_note)
values (tests.order_id('p1b-sale-cash-2'), 'R-legacy0001', 400, 'pending', public.now_ms(), 'legacy');
select tests.as_user(tests.owner());
select tests.try_exec($$select public.approve_refund((select id from public.refunds where refund_number = 'R-legacy0001'))$$);
reset role;
select is((select status || ':' || refund_number || ':' || vat_amount_halalas from public.refunds where refund_number = 'R-legacy0001'),
  'approved:R-legacy0001:52', 'H1 a legacy pending refund keeps its number and gets VAT on approval');

select is((select settlement_status from public.refunds where idempotency_key = 'p1b-refund-2'), 'awaiting_payout',
  'P26 an owner cash refund without an open drawer waits for a cashier to pay it out');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.confirm_refund_settlement(tests.refund_id('p1b-refund-2'))$$);
select tests.try_exec($$select public.confirm_refund_settlement((select id from public.refunds where refund_number = 'R-legacy0001'))$$);
reset role;
select is((select string_agg(settlement_status, ',' order by amount_halalas) from public.refunds where idempotency_key = 'p1b-refund-2' or refund_number = 'R-legacy0001'),
  'settled,settled', 'P27 the cashier pays out awaiting cash refunds from their drawer');

-- ================================================================ REFUND IN A LATER SHIFT, OLD SALE DATE
-- shift A: opening 10000 + cash sales 6000 - cash refunds (1000 + 3000 + 400) = 11600
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.close_shift(11600, '')$$);
reset role;
select is((select status || ':' || expected_cash_halalas || ':' || cash_refunds_halalas from public.shifts
  where cashier_id = tests.cashier() order by opened_at limit 1), 'closed:11600:4400', 'C1 expected cash subtracts refunds paid in the shift');

update public.orders set date_key = '2000-02-01' where idempotency_key = 'p1b-sale-cash-2';  -- sale from an earlier day
select tests.as_user(tests.cashier());
select public.open_shift(5000);
select tests.try_exec($$select public.create_refund(tests.order_id('p1b-sale-cash-2'), 1600, 'quality', 'later complaint', 'cash', 'p1b-refund-later')$$);
reset role;
select tests.as_user(tests.owner());
select tests.try_exec($$select public.approve_refund(tests.refund_id('p1b-refund-later'))$$);
reset role;
select is((select paid_shift_id from public.refunds where idempotency_key = 'p1b-refund-later'),
  (select id from public.shifts where cashier_id = tests.cashier() and status = 'open'), 'L1 a later refund is paid from the shift open now');
select is((select business_date from public.refunds where idempotency_key = 'p1b-refund-later'), tests.today(), 'L2 a later refund belongs to the day it is approved');
select is((select count(*)::int from public.daily_summaries where id = '2000-02-01'), 0, 'L3 the original sale day is not changed by a later refund');
select is((select expected_cash_halalas from public.shifts where cashier_id = tests.cashier() and status = 'closed'), 11600,
  'L4 a closed shift is not changed by a later refund');
select ok(not tests.try_exec($$update public.shifts set actual_cash_halalas = 1 where status = 'closed'$$),
  'L5 a closed shift cannot be changed even by the database owner');

-- ================================================================ GROUP ORDERS
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_group_order('1B Umrah A', '0500000001', 'Hotel', 'pickup', public.now_ms(),
  '[{"menu_id":"b1000000-0000-4000-8000-000000000001","quantity":5}]', 'not_paid', 'p1b-group-a', 3000, 'cash', '')$$);
select tests.try_exec($$select public.create_group_order('1B Umrah A', '0500000001', 'Hotel', 'pickup', public.now_ms(),
  '[{"menu_id":"b1000000-0000-4000-8000-000000000001","quantity":5}]', 'not_paid', 'p1b-group-a', 3000, 'cash', '')$$);
reset role;
select is((select count(*)::int from public.group_orders where group_name = '1B Umrah A'), 1, 'G1 duplicate group order request creates one order');
select is((select paid_halalas || ':' || balance_halalas || ':' || payment_status || ':' || status from public.group_orders where group_name = '1B Umrah A'),
  '3000:7000:partially_paid:pending', 'G2 deposit is recorded; balance and payment status are separate from fulfilment');
select is((select count(*)::int from public.payments where group_order_id = tests.group_id('1B Umrah A') and kind = 'group_deposit' and shift_id is not null), 1,
  'G3 deposit is one payment row, in the cashier''s shift');

select tests.as_user(tests.cashier());
select tests.try_exec($$select public.record_group_payment(tests.group_id('1B Umrah A'), 4000, 'mada', 'HALA-1', 'p1b-group-a-pay-1')$$);
select tests.try_exec($$select public.record_group_payment(tests.group_id('1B Umrah A'), 4000, 'mada', 'HALA-1', 'p1b-group-a-pay-1')$$);
select tests.try_exec($$select public.record_group_payment(tests.group_id('1B Umrah A'), 4000, 'cash', '', 'p1b-group-a-pay-over')$$);
reset role;
select is((select paid_halalas || ':' || balance_halalas from public.group_orders where group_name = '1B Umrah A'), '7000:3000',
  'G4 second payment counted once; overpayment refused');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.record_group_payment(tests.group_id('1B Umrah A'), 3000, 'bank_transfer', 'TRX-9', 'p1b-group-a-pay-2')$$);
reset role;
select is((select payment_status || ':' || balance_halalas from public.group_orders where group_name = '1B Umrah A'), 'paid:0', 'G5 full settlement');
select is((select coalesce(group_sales_halalas, 0) from public.daily_summaries where id = tests.today()), 0, 'G6 payments alone are not revenue');
select tests.as_user(tests.cashier());
select tests.try_exec($$update public.group_orders set status = 'completed' where group_name = '1B Umrah A'$$);
reset role;
select is((select status from public.group_orders where group_name = '1B Umrah A'), 'pending', 'G7 status cannot be changed directly');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.complete_group_order(tests.group_id('1B Umrah A'))$$);
select tests.try_exec($$select public.complete_group_order(tests.group_id('1B Umrah A'))$$);
reset role;
select is((select group_sales_halalas from public.daily_summaries where id = tests.today()), 10000, 'G8 revenue is recognised once, on completion');

-- cancellation and deposit return
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_group_order('1B Umrah B', '0500000002', 'Hotel', 'delivery', public.now_ms(),
  '[{"menu_id":"b1000000-0000-4000-8000-000000000001","quantity":2}]', 'not_paid', 'p1b-group-b', 1000, 'cash', '')$$);
select tests.try_exec($$select public.cancel_group_order(tests.group_id('1B Umrah B'), 'trip cancelled')$$);
reset role;
select is((select status from public.group_orders where group_name = '1B Umrah B'), 'pending', 'G9 a cashier cannot cancel a paid order');
select tests.as_user(tests.owner());
select tests.try_exec($$select public.cancel_group_order(tests.group_id('1B Umrah B'), 'trip cancelled')$$);
select tests.try_exec($$select public.create_group_refund(tests.group_id('1B Umrah B'), 1500, 'customer_cancelled', 'return deposit', 'cash', 'p1b-group-b-ref-over')$$);
select tests.try_exec($$select public.create_group_refund(tests.group_id('1B Umrah B'), 1000, 'customer_cancelled', 'return deposit', 'cash', 'p1b-group-b-ref')$$);
reset role;
select is((select status || ':' || balance_halalas from public.group_orders where group_name = '1B Umrah B'), 'cancelled:0', 'G10 owner can cancel; nothing is due');
select is((select count(*)::int from public.refunds where idempotency_key = 'p1b-group-b-ref-over'), 0, 'G11 deposit return cannot exceed the deposit');
select is((select revenue_reversal::text || ':' || vat_amount_halalas || ':' || settlement_status from public.refunds where idempotency_key = 'p1b-group-b-ref'),
  'false:0:awaiting_payout', 'G12 returning a deposit is not a sales refund (no VAT)');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.confirm_refund_settlement(tests.refund_id('p1b-group-b-ref'))$$);
reset role;
select is((select paid_shift_id from public.refunds where idempotency_key = 'p1b-group-b-ref'),
  (select id from public.shifts where cashier_id = tests.cashier() and status = 'open'), 'G12b the deposit is paid back from the cashier''s open drawer');
select is((select payment_status from public.group_orders where group_name = '1B Umrah B'), 'refunded', 'G13 payment status shows the refund');

-- the Phase 1A app call (8 arguments, payment_status paid) still works
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_group_order('1B Umrah C', '', '', 'pickup', public.now_ms(),
  '[{"menu_id":"b1000000-0000-4000-8000-000000000002","quantity":4}]', 'paid', 'p1b-group-c')$$);
reset role;
select is((select paid_halalas || ':' || payment_status from public.group_orders where group_name = '1B Umrah C'), '2000:paid',
  'G14 the previous app version can still create a paid group order');

-- ================================================================ CASH CLOSING (shift B)
select tests.as_user(tests.cashier());
select public.finalize_sale('[{"menu_id":"b1000000-0000-4000-8000-000000000002","quantity":1}]', '[{"method":"cash","amount_halalas":500}]', 0, 'p1b-sale-cash-3');
select public.record_cash_movement('cash_in', 200, 'change float');
select public.record_cash_movement('cash_out', 300, 'cash drop');
reset role;
select tests.as_user(tests.owner());
select tests.try_exec($$select public.record_expense('supplies', 'napkins', 700, 'cash', public.business_date_key(), 'p1b-exp-1',
  (select id from public.shifts where cashier_id = tests.cashier() and status = 'open'))$$);
select tests.try_exec($$select public.record_expense('supplies', 'card expense', 700, 'mada', public.business_date_key(), 'p1b-exp-2',
  (select id from public.shifts where cashier_id = tests.cashier() and status = 'open'))$$);
reset role;
select is((select count(*)::int from public.expenses where idempotency_key = 'p1b-exp-2'), 0, 'C2 only cash expenses can be paid from a drawer');
-- expected = 5000 opening + 500 sale + (3000 + 1000) group cash + 200 in - (1600 + 1000) refunds - 700 expense - 300 out = 6100
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.close_shift(6000, '')$$);
reset role;
select is((select status from public.shifts where cashier_id = tests.cashier() and opening_cash_halalas = 5000), 'open', 'C3 a cash difference needs a note');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.close_shift(6000, 'one note missing')$$);
reset role;
select is((select concat_ws(':', expected_cash_halalas, cash_sales_halalas, cash_group_payments_halalas, cash_in_halalas,
  cash_refunds_halalas, cash_expenses_halalas, cash_out_halalas, cash_difference_halalas)
  from public.shifts where cashier_id = tests.cashier() and opening_cash_halalas = 5000),
  '6100:500:4000:200:2600:700:300:-100', 'C4 cash closing formula and stored breakdown');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.review_shift((select id from public.shifts where opening_cash_halalas = 5000 and cashier_id = tests.cashier()), 'ok')$$);
reset role;
select tests.as_user(tests.owner());
select tests.try_exec($$select public.review_shift((select id from public.shifts where opening_cash_halalas = 5000 and cashier_id = tests.cashier()), '')$$);
reset role;
select is((select status from public.shifts where opening_cash_halalas = 5000 and cashier_id = tests.cashier()), 'closed',
  'C5 cashiers cannot review; a difference needs a review note');
select tests.as_user(tests.owner());
select tests.try_exec($$select public.review_shift((select id from public.shifts where opening_cash_halalas = 5000 and cashier_id = tests.cashier()), 'counted again, 1 SAR short')$$);
reset role;
select is((select status || ':' || (approved_by = tests.owner())::text from public.shifts where opening_cash_halalas = 5000 and cashier_id = tests.cashier()),
  'reviewed:true', 'C6 owner review is recorded with the reviewer');

-- ================================================================ ELECTRONIC SETTLEMENT
-- system mada today: 500 sale + 4000 group payment - 500 refund = 4000
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.record_settlement_report('terminal', public.business_date_key(), 'mada', 'POS-01', 4500, 500, 50, 3950, 'BATCH-1', null, '', 'p1b-settle-1')$$);
reset role;
select is((select count(*)::int from public.settlement_reports), 0, 'E1 cashiers cannot record settlement reports');
create temp table before_settle as select total_sales_halalas t, (select count(*) from public.payments) p from public.daily_summaries where id = tests.today();
grant select on before_settle to authenticated;
select tests.as_user(tests.owner());
select tests.try_exec($$select public.record_settlement_report('terminal', public.business_date_key(), 'mada', 'POS-01', 4500, 500, 50, 3950, 'BATCH-1', null, '', 'p1b-settle-1')$$);
select tests.try_exec($$select public.record_settlement_report('terminal', public.business_date_key(), 'mada', 'POS-01', 4500, 500, 50, 3950, 'BATCH-1', null, '', 'p1b-settle-1')$$);
reset role;
select is((select count(*)::int from public.settlement_reports), 1, 'E2 owner records a terminal report once');
select is((select total_sales_halalas from public.daily_summaries where id = tests.today()) || ':' || (select count(*) from public.payments),
  (select t || ':' || p from before_settle), 'E3 a settlement is not a sale and not a payment');
select tests.as_user(tests.owner());
create temp table recon as select * from public.electronic_reconciliation(public.business_date_key(), public.business_date_key()) where payment_method = 'mada';
reset role;
select is((select concat_ws(':', system_received, system_refunded, system_net, fees, difference) from recon), '4500:500:4000:50:0',
  'E4 reconciliation matches terminal totals, shows fees, no discrepancy');
-- a bank settlement covering every electronic method: mada 4500 + bank transfer 3000 in, 500 out
select tests.as_user(tests.owner());
select tests.try_exec($$select public.record_settlement_report('bank', public.business_date_key(), 'all', '', 7500, 500, 120, 6880, 'BANK-STMT-1', null, '', 'p1b-settle-2')$$);
create temp table recon_all as select * from public.electronic_reconciliation(public.business_date_key(), public.business_date_key()) where payment_method = 'all';
reset role;
select is((select concat_ws(':', system_net, fees, difference) from recon_all), '7000:120:0',
  'E5 an all-methods bank settlement is compared with all electronic payments');

-- ================================================================ PURCHASES
select tests.as_user(tests.owner());
select tests.try_exec($$select public.create_purchase('d1000000-0000-4000-8000-000000000001',
  '[{"inventory_id":"c1000000-0000-4000-8000-000000000001","quantity":10,"unit_cost_halalas":300},{"inventory_id":"c1000000-0000-4000-8000-000000000002","quantity":2.5,"unit_cost_halalas":1000}]',
  825, 'INV-1', '', 1000, 'cash', 'p1b-purchase-1')$$);
select tests.try_exec($$select public.create_purchase('d1000000-0000-4000-8000-000000000001',
  '[{"inventory_id":"c1000000-0000-4000-8000-000000000001","quantity":10,"unit_cost_halalas":300},{"inventory_id":"c1000000-0000-4000-8000-000000000002","quantity":2.5,"unit_cost_halalas":1000}]',
  825, 'INV-1', '', 1000, 'cash', 'p1b-purchase-1')$$);
-- interrupted: second line is unknown, the whole purchase must roll back
select tests.try_exec($$select public.create_purchase('d1000000-0000-4000-8000-000000000001',
  '[{"inventory_id":"c1000000-0000-4000-8000-000000000001","quantity":5,"unit_cost_halalas":300},{"inventory_id":"c1000000-0000-4000-8000-0000000000ff","quantity":1,"unit_cost_halalas":1}]',
  0, 'INV-2', '', 0, null, 'p1b-purchase-2')$$);
reset role;
select is((select concat_ws(':', subtotal_halalas, vat_halalas, total_halalas, paid_halalas, payment_status) from public.purchases where idempotency_key = 'p1b-purchase-1'),
  '5500:825:6325:1000:partially_paid', 'U1 purchase totals, VAT and payment status');
select is((select quantity::text from public.inventory where id = 'c1000000-0000-4000-8000-000000000001') || '/' ||
  (select quantity::text from public.inventory where id = 'c1000000-0000-4000-8000-000000000002'), '20/6.5',
  'U2 stock received exactly once despite a retry; failed purchase added nothing');
select is((select count(*)::int from public.purchases where idempotency_key = 'p1b-purchase-2'), 0, 'U3 a failed purchase leaves no partial record');
select is((select count(*)::int from public.expenses where description like '%INV-1%' or category = 'purchase'), 0, 'U4 a purchase does not create an expense');
select tests.as_user(tests.owner());
select tests.try_exec($$select public.record_supplier_payment((select id from public.purchases where idempotency_key = 'p1b-purchase-1'), 6000, 'bank_transfer', 'TRX', 'p1b-sp-over')$$);
select tests.try_exec($$select public.record_supplier_payment((select id from public.purchases where idempotency_key = 'p1b-purchase-1'), 5325, 'bank_transfer', 'TRX', 'p1b-sp-1')$$);
create temp table balances as select * from public.supplier_balances();
select tests.try_exec($$insert into public.purchases (purchase_number, date_key) values ('P-HACK', '2026-01-01')$$);
reset role;
select is((select balance_halalas from balances where supplier_name = '1B Supplier'), 0, 'U5 supplier balance after payments; overpayment refused');
select is((select count(*)::int from public.purchases where purchase_number = 'P-HACK'), 0, 'U6 purchases cannot be inserted directly');
select tests.as_user(tests.cashier());
select tests.try_exec($$select public.create_purchase('d1000000-0000-4000-8000-000000000001',
  '[{"inventory_id":"c1000000-0000-4000-8000-000000000001","quantity":1,"unit_cost_halalas":1}]', 0, '', '', 0, null, 'p1b-purchase-cashier')$$);
reset role;
select is((select count(*)::int from public.purchases where idempotency_key = 'p1b-purchase-cashier'), 0, 'U7 cashiers cannot record purchases');

-- ================================================================ REPORT
select tests.as_user(tests.owner());
create temp table rep as select public.restaurant_financial_report(public.business_date_key(), public.business_date_key()) r;
reset role;
select is((select (r->'pos_sales'->>'net_inc_vat_halalas')::int from rep), 4000 + 500 + 500, 'R1 POS sales today (sale moved to 2000-02-01 is excluded)');
select is((select (r->'refunds'->>'approved_halalas')::int from rep), 1000 + 3000 + 400 + 500 + 1600, 'R2 sales refunds approved today');
select is((select (r->'refunds'->>'deposit_returns_halalas')::int from rep), 1000, 'R3 deposit returns are shown apart from sales refunds');
select is((select (r->'group_orders'->>'revenue_inc_vat_halalas')::int from rep), 10000, 'R4 group revenue only for completed orders');
select ok((select r->>'estimate_note' like 'Preliminary operational estimate%' from rep), 'R5 sales minus expenses is labelled a preliminary operational estimate');
select tests.as_user(tests.cashier());
select ok(not tests.try_exec($$select public.restaurant_financial_report('2000-01-01', '2099-01-01')$$), 'R6 cashiers cannot read the financial report');
reset role;

select * from finish();
rollback;
