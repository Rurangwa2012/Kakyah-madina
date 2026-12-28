-- Phase 3A permission hardening (pgTAP). Synthetic data only; rolled back at the end.
-- Run locally with:  npx supabase test db

begin;
create extension if not exists pgtap with schema extensions;
select plan(66);

create schema if not exists tests;
grant usage on schema tests to anon, authenticated;

-- The error text of a statement, or null when it succeeds (so each denial is checked for its reason).
create or replace function tests.error_of(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create or replace function tests.try_exec(p_sql text) returns boolean
language plpgsql as $$
begin
  execute p_sql;
  return true;
exception when others then
  raise notice 'try_exec rejected: %', sqlerrm;
  return false;
end $$;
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
create or replace function tests.biz(p_code text) returns uuid language sql security definer set search_path = public as $$
  select id from public.businesses where code = p_code $$;
create or replace function tests.membership(p_user uuid, p_role text) returns uuid
language sql security definer set search_path = public as $$
  select m.id from public.business_memberships m join public.roles r on r.id = m.role_id
  where m.user_id = p_user and r.code = p_role and m.active limit 1 $$;
create or replace function tests.v(p_n int) returns uuid language sql as $$
  select ('a3000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
grant execute on all functions in schema tests to anon, authenticated;

-- ---------------------------------------------------------------- synthetic people
--  1 group owner A        2 restaurant owner        3 cashier
--  4 restaurant manager   5 menu editor (custom role with only menu + access)
--  6 laundry accountant   7 restaurant investor     8 group accountant
--  9 group owner B (added later)   10 target account without access
insert into auth.users (id, email, raw_user_meta_data)
select tests.v(n), 'p3-' || n || '@test.invalid', json_build_object('name', 'P3 User ' || n)::jsonb
from generate_series(1, 10) n;
update public.profiles set active = true where id in (select tests.v(n) from generate_series(1, 10) n);

-- Only owner A exists as group owner in this test (others from earlier files are set aside).
update public.business_memberships m set active = false
where m.active and m.role_id in (select id from public.roles where code in ('group_owner', 'super_admin'))
  and m.user_id not in (select tests.v(n) from generate_series(1, 10) n);
select public.bootstrap_group_owner('p3-1@test.invalid');
select public.service_grant_membership(tests.v(2), 'KY-RESTAURANT', 'restaurant_owner');
select public.service_grant_membership(tests.v(3), 'KY-RESTAURANT', 'restaurant_cashier');
select public.service_grant_membership(tests.v(4), 'KY-RESTAURANT', 'restaurant_manager');
insert into public.roles (code, name, scope, business_type) values ('p3_menu_editor', 'P3 menu editor', 'business', 'restaurant');
insert into public.role_permissions (role_id, permission_code)
select id, unnest(array['business.access', 'restaurant.menu']) from public.roles where code = 'p3_menu_editor';
select public.service_grant_membership(tests.v(5), 'KY-RESTAURANT', 'p3_menu_editor');
select public.service_grant_membership(tests.v(6), 'KY-LAUNDRY', 'business_accountant');
select public.service_grant_membership(tests.v(7), 'KY-RESTAURANT', 'investor');
select public.service_grant_membership(tests.v(8), null, 'group_accountant');
update public.settings set require_open_shift = false where id = 'restaurant';
insert into public.orders (id, order_number, total_halalas, subtotal_halalas, date_key, payment_method, status)
  values ('e3000000-0000-4000-8000-000000000001', 'S-P3-0001', 2000, 2000, '2000-01-02', 'cash', 'completed');

-- ================================================================ 1. specific restaurant permissions
select is((select count(*)::int from public.permissions where code in ('restaurant.menu', 'restaurant.refund.request',
  'restaurant.refund.approve', 'restaurant.refund.payout', 'restaurant.inventory.manage', 'restaurant.shift.close',
  'restaurant.shift.review')), 7, 'H1 the seven specific restaurant permissions exist');

select tests.as_user(tests.v(3));
select ok(public.restaurant_can('restaurant.refund.request') and public.restaurant_can('restaurant.refund.payout')
  and public.restaurant_can('restaurant.shift.close'), 'H2 cashier keeps refund request, payout from own drawer and shift close');
select ok(not public.restaurant_can('restaurant.refund.approve') and not public.restaurant_can('restaurant.shift.review')
  and not public.restaurant_can('restaurant.menu') and not public.restaurant_can('restaurant.inventory.manage'),
  'H3 cashier has no approval, review, menu or stock-item powers');
select is(tests.error_of($$select public.approve_refund(gen_random_uuid(), null)$$), 'Refund approval permission required',
  'H4 cashier cannot approve a refund');
select is(tests.error_of($$select public.reject_refund(gen_random_uuid(), 'no')$$), 'Refund approval permission required',
  'H5 cashier cannot reject a refund');
select is(tests.error_of($$select public.review_shift(gen_random_uuid(), '')$$), 'Shift review permission required',
  'H6 cashier cannot review shifts');
select ok(not tests.try_exec($$insert into public.menu (name, price_halalas, available) values ('P3 hack', 1, true)$$),
  'H7 cashier cannot add menu items');
select is(tests.error_of($$select public.record_expense('other', 'x', 100, 'cash', '2000-01-02', 'p3-exp-c', null)$$),
  'Expense recording permission required', 'H8 cashier cannot record expenses');
select is(tests.error_of($$select public.record_settlement_report('hala', '2000-01-02', 'mada', 'POS-01', 1, 0, 0, 1, 'r', '2000-01-02', '', 'p3-set-c')$$),
  'Reconciliation permission required', 'H9 cashier cannot record settlement reports');
select is(tests.error_of($$select public.create_refund('e3000000-0000-4000-8000-000000000001', 100, 'quality', 'cold', 'cash', 'p3-ref-c')$$),
  null, 'H10 cashier can still request a refund');
select is((select status from public.refunds where idempotency_key = 'p3-ref-c'), 'pending',
  'H11 the cashier''s request waits for approval');
reset role;

select tests.as_user(tests.v(4));
select ok(public.restaurant_can('restaurant.refund.request') and not public.restaurant_can('restaurant.refund.approve'),
  'H12 manager requests refunds but cannot approve (limit 0 SAR until the owner approves one)');
select is(tests.error_of($$select public.approve_refund((select id from public.refunds where idempotency_key = 'p3-ref-c'), null)$$),
  'Refund approval permission required', 'H13 manager approval is refused');
select is(tests.error_of($$select public.review_shift(gen_random_uuid(), '')$$), 'Shift review permission required',
  'H14 manager does not review shifts by default');
reset role;

select tests.as_user(tests.v(5));
select ok(tests.try_exec($$insert into public.menu (name, price_halalas, available) values ('P3 Mandi', 2500, true)$$),
  'H15 a menu-only role edits the menu');
select ok(not public.is_staff(), 'H16 menu-only role cannot sell');
select is(tests.error_of($$select public.approve_refund(gen_random_uuid(), null)$$), 'Refund approval permission required',
  'H17 menu-only role cannot approve refunds');
select is(tests.error_of($$select public.restaurant_financial_report('2000-01-01', '2000-01-31')$$), 'Owner access required',
  'H18 menu-only role cannot read financial reports');
reset role;

select tests.as_user(tests.v(2));
select ok(public.restaurant_can('restaurant.refund.approve') and public.restaurant_can('restaurant.shift.review')
  and public.restaurant_can('restaurant.menu') and public.restaurant_can('restaurant.inventory.manage')
  and public.restaurant_can('finance.expense.record') and public.restaurant_can('finance.payment.reconcile'),
  'H19 restaurant owner keeps every power they had');
select is(tests.error_of($$select public.approve_refund((select id from public.refunds where idempotency_key = 'p3-ref-c'), null)$$),
  null, 'H20 restaurant owner approves the refund');
select is(tests.error_of($$select public.record_expense('other', 'P3 gas', 1500, 'cash', '2000-01-02', 'p3-exp-o', null)$$),
  null, 'H21 restaurant owner records an expense');
select ok(not public.restaurant_can('finance.journal.post') and not public.restaurant_can('finance.period.close')
  and not public.restaurant_can('finance.distribution.approve'), 'H22 restaurant owner has no ledger, period or distribution powers');
reset role;

-- ================================================================ 2. delegation stays within scope
select tests.as_user(tests.v(2));
select is(tests.error_of(format('select public.assign_membership(%L, null, %L, null)', tests.v(10), 'group_accountant')),
  'Not allowed to grant this role', 'D1 restaurant owner cannot grant a group finance role');
select is(tests.error_of(format('select public.assign_membership(%L, %L, %L, null)', tests.v(10), tests.biz('KY-LAUNDRY'), 'laundry_worker')),
  'Not allowed to grant this role', 'D2 restaurant owner cannot grant roles in another business');
select is(tests.error_of(format('select public.assign_membership(%L, %L, %L, null)', tests.v(10), tests.biz('KY-RESTAURANT'), 'investor')),
  'Not allowed to grant this role', 'D3 appointing an investor needs the investor-agreements permission');
select is(tests.error_of(format('select public.assign_membership(%L, %L, %L, null)', tests.v(10), tests.biz('KY-RESTAURANT'), 'restaurant_cashier')),
  null, 'D4 restaurant owner can still hire a cashier');
reset role;
select tests.as_user(tests.v(4));
select is(tests.error_of(format('select public.assign_membership(%L, %L, %L, null)', tests.v(10), tests.biz('KY-RESTAURANT'), 'chef')),
  'Not allowed to grant this role', 'D5 manager without staff administration cannot grant roles');
reset role;
-- A staff administrator who lacks refund approval cannot hand out a role that has it.
insert into public.roles (code, name, scope, business_type) values ('p3_hr', 'P3 HR', 'business', 'restaurant');
insert into public.role_permissions (role_id, permission_code)
select id, unnest(array['business.access', 'business.users', 'restaurant.sell']) from public.roles where code = 'p3_hr';
select public.service_grant_membership(tests.v(4), 'KY-RESTAURANT', 'p3_hr');
select tests.as_user(tests.v(4));
select is(tests.error_of(format('select public.assign_membership(%L, %L, %L, null)', tests.v(10), tests.biz('KY-RESTAURANT'), 'restaurant_owner')),
  'Not allowed to grant this role', 'D6 staff administrator cannot grant powers they do not hold');
select is(tests.error_of(format('select public.assign_membership(%L, %L, %L, null)', tests.v(4), tests.biz('KY-RESTAURANT'), 'restaurant_owner')),
  'You cannot change your own access', 'D7 nobody changes their own access');
reset role;

-- ================================================================ 3. group ownership
select tests.as_user(tests.v(1), 'aal2');
select is(tests.error_of(format('select public.assign_membership(%L, null, %L, null)', tests.v(10), 'group_owner')),
  'Not allowed to grant this role', 'G1 even the group owner cannot hand out group ownership from the app');
select is(tests.error_of(format('select public.assign_membership(%L, null, %L, null)', tests.v(10), 'super_admin')),
  'Not allowed to grant this role', 'G2 super admin cannot be granted from the app');
select is(tests.error_of(format('select public.assign_membership(%L, null, %L, null)', tests.v(8), 'auditor')),
  null, 'G3 the group owner still grants other group roles');
reset role;
select ok(not has_function_privilege('authenticated', 'public.bootstrap_group_owner(text,boolean)', 'execute'),
  'G4 only the service script can grant group ownership');
select is(tests.error_of($$select public.bootstrap_group_owner('p3-9@test.invalid')$$),
  'A group owner already exists; pass p_allow_additional => true to add another', 'G5 a second owner needs an explicit decision');
select is(tests.error_of($$update public.business_memberships set active = false where id = tests.membership(tests.v(1), 'group_owner')$$),
  'The last group owner cannot be removed', 'G6 the last group owner cannot be revoked');
select is(tests.error_of(format('update public.profiles set active = false where id = %L', tests.v(1))),
  'The last group owner cannot be deactivated', 'G7 the last group owner cannot be deactivated');
select is(tests.error_of($$delete from public.business_memberships where id = tests.membership(tests.v(1), 'group_owner')$$),
  'The last group owner cannot be removed', 'G8 the last group owner''s membership cannot be deleted');
select is(tests.error_of($$select public.bootstrap_group_owner('p3-9@test.invalid', true)$$), null, 'G9 a deliberate second owner is accepted');
select is(tests.error_of($$update public.business_memberships set active = false where id = tests.membership(tests.v(1), 'group_owner')$$),
  null, 'G10 with two owners one can step down');
select is((select count(*)::int from public.audit_logs where action = 'GROUP_OWNER_GRANTED' and meta->>'user_id' = tests.v(9)::text), 1,
  'G11 the grant of group ownership is in the activity log');
select tests.as_user(tests.v(9), 'aal2');
select is(tests.error_of(format('select public.revoke_membership(%L, %L)', tests.membership(tests.v(9), 'group_owner'), 'x')),
  'You cannot change your own access', 'G12 the owner cannot remove their own ownership from the app');
reset role;

-- ================================================================ 4. finance permissions
select is((select count(*)::int from public.permissions where code in ('finance.summary', 'finance.reports',
  'finance.expense.record', 'finance.expense.approve', 'finance.journal.post', 'finance.adjustment.approve',
  'finance.payment.reconcile', 'finance.period.close', 'finance.investor.manage', 'finance.distribution.approve')), 10,
  'F1 the ten finance permissions exist');
select ok((select bool_and(sensitive) from public.permissions where code in ('finance.expense.approve', 'finance.journal.post',
  'finance.adjustment.approve', 'finance.period.close', 'finance.investor.manage', 'finance.distribution.approve')),
  'F2 approvals, journals, period closing and investor powers need MFA when MFA is required');
select tests.as_user(tests.v(8));
select ok(public.restaurant_can('finance.journal.post') and public.restaurant_can('finance.payment.reconcile')
  and not public.restaurant_can('finance.expense.approve') and not public.restaurant_can('finance.period.close')
  and not public.restaurant_can('finance.distribution.approve') and not public.restaurant_can('finance.investor.manage'),
  'F3 accountant records and reconciles but does not approve, close periods or pay investors');
select ok(not public.is_staff() and not public.restaurant_can('restaurant.refund.approve'), 'F4 accountant has no restaurant operations');
reset role;
select tests.as_user(tests.v(9), 'aal2');  -- owner A stepped down in G10
select ok(public.has_permission(tests.biz('KY-CATERING'), 'finance.distribution.approve')
  and public.has_permission(tests.biz('KY-LAUNDRY'), 'finance.period.close'), 'F5 the group owner holds every finance permission');
reset role;
select tests.as_user(tests.v(3));
select ok(not exists (select 1 from public.permissions p where p.code like 'finance.%' and public.restaurant_can(p.code)),
  'F6 cashiers hold no finance permission');
reset role;

-- ================================================================ 5. financial isolation between businesses
select tests.as_user(tests.v(6));
select ok(public.has_permission(tests.biz('KY-LAUNDRY'), 'finance.reports'), 'I1 laundry accountant reads laundry finance');
select ok(tests.error_of($$select public.restaurant_financial_report('2000-01-01', '2000-01-31')$$) is not null,
  'I2 ...but not the restaurant report');
select ok(tests.error_of(format('select public.finance_summary(%L, %L, %L)', tests.biz('KY-RESTAURANT'), '2000-01-01', '2000-01-31')) is not null,
  'I3 ...nor the restaurant summary');
select ok(tests.error_of($$select public.finance_consolidated('2000-01-01', '2000-01-31')$$) is not null,
  'I4 ...nor the consolidated group view');
select ok(tests.error_of($$select public.electronic_reconciliation('2000-01-01', '2000-01-31')$$) is not null
  and tests.error_of($$select public.supplier_balances()$$) is not null, 'I5 ...nor restaurant reconciliation or supplier balances');
select is((select count(*)::int from public.payments) + (select count(*)::int from public.expenses)
  + (select count(*)::int from public.settlement_reports) + (select count(*)::int from public.daily_summaries)
  + (select count(*)::int from public.orders) + (select count(*)::int from public.refunds), 0,
  'I6 ...and reads no restaurant payments, expenses, settlements, summaries, orders or refunds');
select is((select count(*)::int from storage.objects where bucket_id = 'receipts'), 0, 'I7 ...and no stored receipts');
reset role;
select tests.as_user(tests.v(7));
select ok(tests.error_of(format('select public.finance_summary(%L, %L, %L)', tests.biz('KY-RESTAURANT'), '2000-01-01', '2000-01-31')) is null,
  'I8 restaurant investor reads the restaurant summary');
select ok(tests.error_of(format('select public.finance_summary(%L, %L, %L)', tests.biz('KY-CATERING'), '2000-01-01', '2000-01-31')) is not null,
  'I9 ...but not catering (no other business is included automatically)');
select ok(tests.error_of(format('select public.finance_business_report(%L, %L, %L)', tests.biz('KY-RESTAURANT'), '2000-01-01', '2000-01-31')) is not null,
  'I10 ...and no full report');
reset role;
select is((select scope from public.roles where code = 'investor'), 'business', 'I11 investor is a per-business role');

-- ================================================================ 8. translated business names
select tests.as_user(tests.v(6));
select is(tests.error_of(format('select public.admin_set_business_names(%L, %L, %L)', tests.biz('KY-RESTAURANT'), 'مطعم', 'Restoran')),
  'Business settings access required', 'N1 another business cannot rename the restaurant');
reset role;
select tests.as_user(tests.v(9), 'aal2');  -- owner A stepped down in G10
select is(tests.error_of(format('select public.admin_set_business_names(%L, %L, %L)', tests.biz('KY-LAUNDRY'), 'مغسلة كاك ياه', '')),
  null, 'N2 the group owner sets an Arabic name');
select ok(exists (select 1 from jsonb_array_elements(public.my_access()->'businesses') b
  where b->>'code' = 'KY-LAUNDRY' and b->>'name_ar' = 'مغسلة كاك ياه' and b->>'name' = 'Kak Yah Laundry'),
  'N3 the translation is served beside the registered name, which is unchanged');
reset role;
select ok((select name_ar is null and name_ms is null from public.businesses where code = 'KY-RESTAURANT'),
  'N4 no translated name was invented by the migration');

-- ================================================================ 9-10. environment marker and synthetic data
create temporary table env_before on commit drop as select kind from public.deployment_environment where id = 'env';
select ok(public.app_environment() in ('local', 'staging'), 'E1 the test database is marked local (seed) or staging (staging setup)');
select ok(not has_function_privilege('anon', 'public.app_environment()', 'execute')
  and has_function_privilege('authenticated', 'public.app_environment()', 'execute'), 'E2 signed-in users can read the marker; anonymous cannot');
update public.deployment_environment set kind = 'production';
select is(tests.error_of($$insert into auth.users (id, email) values (gen_random_uuid(), 'fake@kakyah.test')$$),
  'Synthetic test accounts are not allowed in production', 'E3 a production database refuses synthetic test accounts');
update public.deployment_environment set kind = (select kind from env_before) where id = 'env';
select ok(not has_table_privilege('authenticated', 'public.deployment_environment', 'update'),
  'E4 nobody can change the marker from the app');

select * from finish();
rollback;
