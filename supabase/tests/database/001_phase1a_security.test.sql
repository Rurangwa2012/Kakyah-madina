-- Phase 1A security and regression tests (pgTAP).
-- Synthetic data only. Run locally with:  npx supabase test db
-- Every attempt runs through tests.try_exec(), which swallows errors, so each check
-- looks at the resulting STATE. This lets the same file run against the old schema
-- (to show the vulnerabilities) and the new one (to show they are fixed).

begin;
create extension if not exists pgtap with schema extensions;
select plan(45);

create schema if not exists tests;
grant usage on schema tests to anon, authenticated;

-- Execute SQL as the current role; true when it ran without error.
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

-- ---------------------------------------------------------------- synthetic data
insert into auth.users (id, email, raw_user_meta_data) values
  ('a0000000-0000-4000-8000-000000000001', 'owner@test.invalid',    '{"name":"Test Owner"}'),
  ('a0000000-0000-4000-8000-000000000002', 'cashier@test.invalid',  '{"name":"Test Cashier"}'),
  ('a0000000-0000-4000-8000-000000000004', 'noprofile@test.invalid', '{}');
update public.profiles set role = 'owner', active = true, inventory_access = true, name = 'Test Owner'
  where id = 'a0000000-0000-4000-8000-000000000001';
update public.profiles set role = 'cashier', active = true, inventory_access = true, name = 'Test Cashier'
  where id = 'a0000000-0000-4000-8000-000000000002';
-- make sure the synthetic owner is the only owner in this test transaction
update public.profiles set role = 'cashier'
  where role = 'owner' and id <> 'a0000000-0000-4000-8000-000000000001';
delete from public.profiles where id = 'a0000000-0000-4000-8000-000000000004';
-- Phase 2: access comes from business memberships (setup only; assertions unchanged)
select public.service_set_restaurant_role('a0000000-0000-4000-8000-000000000001', 'restaurant_owner');
select public.service_set_restaurant_role('a0000000-0000-4000-8000-000000000002', 'restaurant_cashier');
update public.business_memberships set active = false
  where user_id <> 'a0000000-0000-4000-8000-000000000001' and active
    and role_id in (select role_id from public.role_permissions where permission_code = 'restaurant.admin');

insert into public.menu (id, name, price_halalas, available) values
  ('b0000000-0000-4000-8000-000000000001', 'Test Nasi', 2000, true),
  ('b0000000-0000-4000-8000-000000000002', 'Test Teh', 500, true);
insert into public.inventory (id, name, quantity, unit) values
  ('c0000000-0000-4000-8000-000000000001', 'Test Rice', 10, 'kg');
insert into public.daily_summaries (id, date, total_sales_halalas, expenses_halalas)
  values ('2000-01-01', '2000-01-01', 12345, 100);
insert into public.group_orders (id, order_number, group_name, total_halalas, payment_status, date_key)
  values ('d0000000-0000-4000-8000-000000000001', 'U-TEST-1', 'Existing group', 4000, 'not_paid', '2000-01-01');

-- ================================================================ SECURITY

-- S1 privilege escalation
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$update public.profiles set role = 'owner' where id = auth.uid()$$);
reset role;
select is((select role from public.profiles where id = 'a0000000-0000-4000-8000-000000000002'),
  'cashier', 'S1 cashier cannot promote themselves to owner');

update public.profiles set inventory_access = false where id = 'a0000000-0000-4000-8000-000000000002';
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$update public.profiles set inventory_access = true where id = auth.uid()$$);
reset role;
select is((select inventory_access from public.profiles where id = 'a0000000-0000-4000-8000-000000000002'),
  false, 'S2 cashier cannot grant themselves inventory access');
update public.profiles set inventory_access = true where id = 'a0000000-0000-4000-8000-000000000002';

select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$update public.profiles set name = 'Renamed Cashier' where id = auth.uid()$$);
reset role;
select is((select name from public.profiles where id = 'a0000000-0000-4000-8000-000000000002'),
  'Renamed Cashier', 'S3 staff can still change their own display name');
update public.profiles set name = 'Test Cashier' where id = 'a0000000-0000-4000-8000-000000000002';

select tests.as_user('a0000000-0000-4000-8000-000000000004');
select tests.try_exec($$insert into public.profiles (id, name, email, role, active)
  values (auth.uid(), 'Me', 'noprofile@test.invalid', 'owner', true)$$);
reset role;
select is((select count(*)::int from public.profiles where id = 'a0000000-0000-4000-8000-000000000004'),
  0, 'S4 a login without a profile cannot create itself as owner');

-- S5 self sign-up
insert into auth.users (id, email) values ('a0000000-0000-4000-8000-000000000003', 'stranger@test.invalid');
select is((select active from public.profiles where id = 'a0000000-0000-4000-8000-000000000003'),
  false, 'S5 a new sign-up gets an inactive profile');
select tests.as_user('a0000000-0000-4000-8000-000000000003');
select is(public.is_staff(), false, 'S6 a new sign-up is not staff');
select is((select count(*)::int from public.group_orders), 0, 'S7 a new sign-up cannot read group orders (customer data)');
select is((select count(*)::int from public.orders), 0, 'S8 a new sign-up cannot read sales');
reset role;

-- S9-S12 anonymous access
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')),
  0, 'S9 anon cannot execute any public function');
select tests.as_anon();
select tests.try_exec($$select public.bump_daily_summary('2000-01-01', 999999)$$);
reset role;
select is((select total_sales_halalas from public.daily_summaries where id = '2000-01-01'),
  12345, 'S10 anon cannot change financial summaries');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind in ('r','v','m')
             and (has_table_privilege('anon', c.oid, 'select') or has_table_privilege('anon', c.oid, 'insert')
                  or has_table_privilege('anon', c.oid, 'update') or has_table_privilege('anon', c.oid, 'delete'))),
  0, 'S11 anon has no table privileges in public');
select tests.as_anon();
select is(tests.try_exec($$select count(*) from public.profiles$$), false, 'S12 anon cannot read staff profiles');
reset role;

-- S13-S16 financial summaries by staff
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$select public.bump_daily_summary('2000-01-01', 999999)$$);
select tests.try_exec($$update public.daily_summaries set total_sales_halalas = 1, expenses_halalas = 0$$);
select tests.try_exec($$delete from public.daily_summaries$$);
reset role;
select is((select total_sales_halalas::bigint * 1000000 + expenses_halalas from public.daily_summaries where id = '2000-01-01'),
  12345::bigint * 1000000 + 100, 'S13 cashier cannot bump, edit or delete financial summaries');
select tests.as_user('a0000000-0000-4000-8000-000000000001');
select tests.try_exec($$update public.daily_summaries set total_sales_halalas = 1$$);
reset role;
select is((select total_sales_halalas from public.daily_summaries where id = '2000-01-01'),
  12345, 'S14 even the owner cannot hand-edit derived summaries');
select is(has_function_privilege('authenticated', 'public.bump_daily_summary(text,integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,integer,integer)', 'execute'),
  false, 'S15 signed-in users cannot call bump_daily_summary');

-- S16-S17 group orders cannot be forged
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$insert into public.group_orders (order_number, group_name, total_halalas, payment_status, date_key)
  values ('U-FAKE', 'Fake', 1, 'paid', '2000-01-01')$$);
select tests.try_exec($$update public.group_orders set total_halalas = 50000000, payment_status = 'paid'
  where id = 'd0000000-0000-4000-8000-000000000001'$$);
reset role;
select is((select count(*)::int from public.group_orders where order_number = 'U-FAKE'),
  0, 'S16 cashier cannot insert a group order with a client total');
select is((select total_halalas || '/' || payment_status from public.group_orders where id = 'd0000000-0000-4000-8000-000000000001'),
  '4000/not_paid', 'S17 cashier cannot change a group order total or payment status');

-- S18-S19 counters
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$update public.counters set value = 0$$);
select tests.try_exec($$insert into public.counters (id, value, prefix) values ('student_orders_x', 0, 'S')$$);
reset role;
select is((select count(*)::int from public.counters where id = 'student_orders_x'), 0,
  'S18 cashier cannot create counters');
select is(has_function_privilege('authenticated', 'public.next_order_number(text,text)', 'execute'),
  false, 'S19 signed-in users cannot burn or reset order numbers via next_order_number');

-- S20-S21 audit log identity
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$insert into public.audit_logs (action, message, actor_id, actor_name, actor_role)
  values ('REFUND_APPROVED', 'forged-audit-row', 'a0000000-0000-4000-8000-000000000001', 'Test Owner', 'owner')$$);
reset role;
select is((select count(*)::int from public.audit_logs where message = 'forged-audit-row'
           and (actor_id = 'a0000000-0000-4000-8000-000000000001' or actor_role = 'owner' or actor_name = 'Test Owner')),
  0, 'S20 audit rows cannot carry another person''s identity');
select tests.as_user('a0000000-0000-4000-8000-000000000003');
select tests.try_exec($$insert into public.audit_logs (action, message) values ('LOGIN', 'stranger-audit-row')$$);
reset role;
select is((select count(*)::int from public.audit_logs where message = 'stranger-audit-row'), 0,
  'S21 non-staff cannot write audit rows');

-- S22-S24 receipts
insert into public.receipts (order_number, kind, html, storage_path) values ('S-TEST-1', 'student', '<p>original receipt</p>', 'S-TEST-1-receipt.html');
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select tests.try_exec($$update public.receipts set html = '<p>tampered</p>' where order_number = 'S-TEST-1'$$);
select tests.try_exec($$insert into public.receipts (order_number, kind, html) values ('S-TEST-2', 'student', '<p>fake receipt body</p>')$$);
select tests.try_exec($$insert into storage.objects (bucket_id, name) values ('receipts', 'S-TEST-1-receipt.html')$$);
reset role;
select is((select html from public.receipts where order_number = 'S-TEST-1'), '<p>original receipt</p>',
  'S22 cashier cannot overwrite a stored receipt');
select is((select count(*)::int from public.receipts where order_number = 'S-TEST-2'), 0,
  'S23 cashier cannot create receipt rows directly');
select is((select count(*)::int from storage.objects where bucket_id = 'receipts' and name = 'S-TEST-1-receipt.html'), 0,
  'S24 cashier cannot write receipt files directly to storage');

-- S25-S26 owner safety
select tests.as_user('a0000000-0000-4000-8000-000000000001');
select tests.try_exec($$update public.profiles set role = 'cashier' where id = auth.uid()$$);
reset role;
select is((select role from public.profiles where id = 'a0000000-0000-4000-8000-000000000001'), 'owner',
  'S25 the last active owner cannot be demoted (lock-out protection)');
select tests.as_user('a0000000-0000-4000-8000-000000000001', 'aal1');
select tests.try_exec($$update public.settings set require_owner_mfa = true where id = 'restaurant'$$);
reset role;
select is((select coalesce((to_jsonb(s) ->> 'require_owner_mfa')::boolean, false) from public.settings s where id = 'restaurant'),
  false, 'S26 owner MFA cannot be made mandatory from a session without MFA (lock-out protection)');

-- S27 inactive staff
update public.profiles set active = false where id = 'a0000000-0000-4000-8000-000000000002';
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select is((select count(*)::int from public.menu), 0, 'S27 a deactivated employee loses access');
reset role;
update public.profiles set active = true where id = 'a0000000-0000-4000-8000-000000000002';

-- ================================================================ REGRESSION
select tests.as_user('a0000000-0000-4000-8000-000000000001');
select is(public.is_owner(), true, 'R1 owner is recognised');
reset role;
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select is(public.is_staff(), true, 'R2 cashier is recognised as staff');
select ok(tests.try_exec($$select public.open_shift(10000)$$), 'R3 cashier can open a shift');
select ok(tests.try_exec($$select public.finalize_sale(
  '[{"menu_id":"b0000000-0000-4000-8000-000000000001","quantity":2}]'::jsonb,
  '[{"method":"cash","amount_halalas":4000}]'::jsonb, 0, 'phase1a-regression-sale-1')$$), 'R4 cashier POS sale succeeds');
select ok(tests.try_exec($$select public.finalize_sale(
  '[{"menu_id":"b0000000-0000-4000-8000-000000000001","quantity":2}]'::jsonb,
  '[{"method":"cash","amount_halalas":4000}]'::jsonb, 0, 'phase1a-regression-sale-1')$$), 'R5 replaying the same sale is accepted');
reset role;
select is((select count(*)::int from public.orders where idempotency_key = 'phase1a-regression-sale-1'), 1,
  'R6 the replayed sale is stored once');
select is((select total_halalas from public.orders where idempotency_key = 'phase1a-regression-sale-1'), 4000,
  'R7 sale total comes from menu prices');
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select ok(tests.try_exec($$select public.record_stock_change('c0000000-0000-4000-8000-000000000001', 'use', 2, 'regression')$$),
  'R8 cashier with inventory access can record stock use');
select ok(tests.try_exec($$select public.close_shift(14000, '')$$), 'R9 cashier can close the shift with matching cash');
reset role;
select is((select expected_cash_halalas from public.shifts where cashier_id = 'a0000000-0000-4000-8000-000000000002' order by opened_at desc limit 1),
  14000, 'R10 shift expected cash = opening + cash sales');

select tests.as_user('a0000000-0000-4000-8000-000000000002');
select ok(tests.try_exec($$select public.create_group_order(
  'Regression group', '0500000000', 'Hotel A', 'pickup', 4102444800000,
  '[{"menu_id":"b0000000-0000-4000-8000-000000000001","quantity":3},{"menu_id":"b0000000-0000-4000-8000-000000000002","quantity":2}]'::jsonb,
  'not_paid', 'phase1a-regression-group-1')$$), 'R11 cashier can create a group order through the protected function');
reset role;
select is((select total_halalas from public.group_orders where group_name = 'Regression group'), 7000,
  'R12 group order total is calculated from menu prices (3 x 20 + 2 x 5 SAR)');
select tests.as_user('a0000000-0000-4000-8000-000000000002');
-- Phase 1B: completion goes through complete_group_order (direct status updates are closed).
select tests.try_exec($$select public.complete_group_order((select id from public.group_orders where group_name = 'Regression group'))$$);
reset role;
select is((select status from public.group_orders where group_name = 'Regression group'), 'completed',
  'R13 staff can still mark a group order completed');

select tests.as_user('a0000000-0000-4000-8000-000000000001');
select ok(tests.try_exec($$select public.record_expense('utilities', 'Regression electricity', 2500, 'cash', '2000-01-01', 'phase1a-regression-exp-1')$$),
  'R14 owner can record an expense');
select tests.try_exec($$select public.record_expense('utilities', 'Regression electricity', 2500, 'cash', '2000-01-01', 'phase1a-regression-exp-1')$$);
select ok(tests.try_exec($$update public.menu set price_halalas = 2100 where id = 'b0000000-0000-4000-8000-000000000002'$$),
  'R15 owner can edit the menu');
select ok(tests.try_exec($$update public.profiles set inventory_access = false where id = 'a0000000-0000-4000-8000-000000000002'$$),
  'R16 owner can change an employee''s permissions');
reset role;
select is((select expenses_halalas from public.daily_summaries where id = '2000-01-01'), 2600,
  'R17 expense is recorded once in the summary (100 + 2500)');
select tests.as_user('a0000000-0000-4000-8000-000000000002');
select ok(tests.try_exec($$insert into public.audit_logs (action, message) values ('LOGIN', 'regression-login')$$),
  'R18 staff can still write their own audit entries');
reset role;

select * from finish();
rollback;
