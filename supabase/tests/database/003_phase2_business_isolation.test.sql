-- Phase 2 central administration and business isolation tests (pgTAP). Synthetic data only.
-- Run locally with:  npx supabase test db
-- Each check runs as a signed-in synthetic user; the transaction is rolled back at the end.

begin;
create extension if not exists pgtap with schema extensions;
select plan(75);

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

-- ids that do not depend on what the current user may read
create or replace function tests.biz(p_code text) returns uuid language sql security definer set search_path = public as $$
  select id from public.businesses where code = p_code $$;
create or replace function tests.membership(p_user uuid, p_role text) returns uuid
language sql security definer set search_path = public as $$
  select m.id from public.business_memberships m join public.roles r on r.id = m.role_id
  where m.user_id = p_user and r.code = p_role and m.active limit 1 $$;
create or replace function tests.u(p_n int) returns uuid language sql as $$
  select ('a2000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
grant execute on all functions in schema tests to anon, authenticated;

-- ---------------------------------------------------------------- synthetic people
--  1 group owner          2 restaurant owner      3 restaurant cashier
--  4 laundry manager only 5 catering employee only 6 group accountant
--  7 investor             8 cashier + laundry manager (one account, two businesses)
--  9 deactivated cashier 10 active account without any membership
insert into auth.users (id, email, raw_user_meta_data)
select tests.u(n), 'p2-' || n || '@test.invalid', json_build_object('name', 'P2 User ' || n)::jsonb
from generate_series(1, 10) n;
update public.profiles set active = true where id in (select tests.u(n) from generate_series(1, 10) n);

select public.service_grant_membership(tests.u(1), null, 'group_owner');
select public.service_grant_membership(tests.u(2), 'KY-RESTAURANT', 'restaurant_owner');
select public.service_grant_membership(tests.u(3), 'KY-RESTAURANT', 'restaurant_cashier');
select public.service_grant_membership(tests.u(4), 'KY-LAUNDRY', 'laundry_manager');
select public.service_grant_membership(tests.u(5), 'KY-CATERING', 'catering_employee');
select public.service_grant_membership(tests.u(6), null, 'group_accountant');
-- Phase 3A: investors are per business (restricted to the business they are given).
select public.service_grant_membership(tests.u(7), 'KY-RESTAURANT', 'investor');
select public.service_grant_membership(tests.u(8), 'KY-RESTAURANT', 'restaurant_cashier');
select public.service_grant_membership(tests.u(8), 'KY-LAUNDRY', 'laundry_manager');
select public.service_grant_membership(tests.u(9), 'KY-RESTAURANT', 'restaurant_cashier');
update public.profiles set active = false where id = tests.u(9);
update public.settings set require_open_shift = false where id = 'restaurant';

insert into public.menu (id, name, price_halalas, available)
  values ('b2000000-0000-4000-8000-000000000001', 'P2 Nasi', 2000, true);
insert into public.orders (id, order_number, total_halalas, subtotal_halalas, date_key, payment_method, status)
  values ('e2000000-0000-4000-8000-000000000001', 'S-P2-0001', 2000, 2000, '2000-01-02', 'cash', 'completed');
insert into public.receipts (order_number, kind, html, storage_path)
  values ('S-P2-0001', 'student', '<html>receipt</html>', 'S-P2-0001.html');

-- ================================================================ registry and backfill
select is((select count(*)::int from public.businesses where code in ('KY-RESTAURANT', 'KY-CATERING', 'KY-LAUNDRY')), 3,
  'B1 the three businesses exist');
select is((select count(*)::int from public.legal_entities), 0, 'B2 no legal entity or VAT number is invented');
select is((select count(*)::int from public.orders where business_id is distinct from tests.biz('KY-RESTAURANT')), 0,
  'B3 every order belongs to Kak Yah Restaurant');
select is((select count(*)::int from public.payments where business_id is distinct from tests.biz('KY-RESTAURANT')), 0,
  'B4 every payment belongs to Kak Yah Restaurant');
select is((select count(*)::int from public.group_orders where business_id is distinct from tests.biz('KY-RESTAURANT')), 0,
  'B5 group orders stay in the restaurant (not reclassified as catering)');
select is((select count(*)::int from public.roles where code in (
  'super_admin', 'group_owner', 'group_accountant', 'auditor', 'financial_reviewer', 'investor',
  'restaurant_manager', 'restaurant_cashier', 'chef', 'kitchen_employee', 'catering_manager', 'catering_employee',
  'production_employee', 'laundry_manager', 'laundry_receptionist', 'laundry_worker')), 16, 'B6 the requested roles exist');

-- ================================================================ restaurant-only users
select tests.as_user(tests.u(3));
select ok(public.can_access_business(tests.biz('KY-RESTAURANT')), 'I1 restaurant cashier enters the restaurant');
select ok(not public.can_access_business(tests.biz('KY-LAUNDRY')), 'I2 restaurant cashier cannot enter laundry');
select ok(not public.can_access_business(tests.biz('KY-CATERING')), 'I3 restaurant cashier cannot enter catering');
select ok(not public.has_permission(tests.biz('KY-RESTAURANT'), 'finance.reports'), 'I4 restaurant cashier has no finance access');
select ok(not tests.try_exec($$select public.finance_business_report(tests.biz('KY-RESTAURANT'), '2000-01-01', '2099-01-01')$$),
  'I5 restaurant cashier cannot read finance reports');
select ok(not tests.try_exec($$select public.finance_consolidated('2000-01-01', '2099-01-01')$$),
  'I6 restaurant cashier cannot read the consolidated report');
select is((select count(*)::int from public.businesses), 1, 'I7 restaurant cashier sees only the restaurant business');
select is((select count(*)::int from public.orders where id = 'e2000000-0000-4000-8000-000000000001'), 1,
  'I8 restaurant cashier still sees restaurant orders');
select ok(not tests.try_exec(format($$select public.assign_membership(%L, null, 'group_owner')$$, tests.u(3))),
  'I9 cashier cannot give themselves group ownership');
select ok(not tests.try_exec(format($$select public.assign_membership(%L, %L, 'restaurant_owner')$$, tests.u(3), tests.biz('KY-RESTAURANT'))),
  'I10 cashier cannot make themselves restaurant owner');
select ok(not tests.try_exec(format($$select public.assign_membership(%L, %L, 'restaurant_cashier')$$, tests.u(10), tests.biz('KY-RESTAURANT'))),
  'I10b cashier cannot grant access to anyone else');
select ok(not tests.try_exec(format($$insert into public.business_memberships (user_id, business_id, role_id)
  values (%L, null, (select id from public.roles where code = 'group_owner'))$$, tests.u(3))),
  'I11 cashier cannot insert memberships directly');
select ok(not tests.try_exec($$delete from public.role_permissions$$), 'I12 role permission rows are read-only for clients');
select ok(not tests.try_exec(format($$select public.admin_set_role_permissions('restaurant_cashier', array['restaurant.admin'])$$)),
  'I13 cashier cannot change role permissions');
reset role;
select is((select count(*)::int from public.business_memberships where user_id = tests.u(3) and active), 1,
  'I14 the cashier still has exactly one membership');
select is((select count(*)::int from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.code = 'restaurant_cashier'), 5, 'I15 cashier role permissions unchanged');
-- (Phase 3A: 5 = access, sell + refund request, refund payout and shift close split out of selling.)

-- ================================================================ laundry-only user
select tests.as_user(tests.u(4));
select ok(public.can_access_business(tests.biz('KY-LAUNDRY')), 'L1 laundry manager enters laundry');
select ok(not public.can_access_business(tests.biz('KY-RESTAURANT')), 'L2 laundry manager cannot enter the restaurant');
select is((select count(*)::int from public.orders), 0, 'L3 laundry manager reads no restaurant orders');
select is((select count(*)::int from public.payments), 0, 'L4 laundry manager reads no restaurant payments');
select is((select count(*)::int from public.menu), 0, 'L5 laundry manager reads no restaurant menu');
select is((select count(*)::int from public.receipts), 0, 'L6 laundry manager reads no receipt rows');
select is((select count(*)::int from storage.objects where bucket_id = 'receipts'), 0, 'L7 laundry manager reads no receipt files');
select is((select count(*)::int from public.refunds), 0, 'L8 laundry manager reads no refunds');
select is((select count(*)::int from public.settings), 0, 'L9 laundry manager reads no restaurant settings');
select is((select count(*)::int from public.businesses), 1, 'L10 laundry manager sees only the laundry business');
select ok(not tests.try_exec($$select public.open_shift(1000, null)$$), 'L11 laundry manager cannot open a restaurant shift');
select ok(not tests.try_exec($$select public.finalize_sale('[{"menu_id":"b2000000-0000-4000-8000-000000000001","qty":1}]'::jsonb,
  '[{"method":"cash","amount_halalas":2000}]'::jsonb, 0, 'p2-sale', null, null)$$), 'L12 laundry manager cannot sell in the restaurant, even with no shift rule');
select ok(not tests.try_exec($$select public.restaurant_financial_report('2000-01-01', '2099-01-01')$$),
  'L13 laundry manager cannot read restaurant reports');
select is((public.my_access()->'businesses'->0->>'code'), 'KY-LAUNDRY', 'L14 my_access lists laundry only');
reset role;

-- ================================================================ catering-only user
select tests.as_user(tests.u(5));
select ok(public.can_access_business(tests.biz('KY-CATERING')), 'K1 catering employee enters catering');
select ok(not public.can_access_business(tests.biz('KY-RESTAURANT')) and not public.can_access_business(tests.biz('KY-LAUNDRY')),
  'K2 catering employee cannot enter restaurant or laundry');
select is((select count(*)::int from public.orders) + (select count(*)::int from public.menu), 0,
  'K3 catering employee reads no restaurant data');
select ok(not tests.try_exec($$select public.finance_summary(tests.biz('KY-CATERING'), '2000-01-01', '2099-01-01')$$),
  'K4 catering employee has no finance access');
reset role;

-- ================================================================ one account, two businesses
select tests.as_user(tests.u(8));
select ok(public.can_access_business(tests.biz('KY-RESTAURANT')) and public.can_access_business(tests.biz('KY-LAUNDRY')),
  'M1 one login reaches both authorised businesses');
select ok(not public.can_access_business(tests.biz('KY-CATERING')), 'M2 but not the business it was never given');
select ok(not public.has_permission(tests.biz('KY-LAUNDRY'), 'restaurant.sell') and not public.has_permission(tests.biz('KY-RESTAURANT'), 'laundry.manage'),
  'M3 permissions do not leak between the two businesses');
select is(jsonb_array_length(public.my_access()->'businesses'), 2, 'M4 workspace switcher data lists exactly two businesses');
reset role;

-- ================================================================ finance roles
select tests.as_user(tests.u(6));
select ok(tests.try_exec($$select public.finance_business_report(tests.biz('KY-RESTAURANT'), '2000-01-01', '2099-01-01')$$),
  'F1 group accountant reads restaurant reports');
select is(public.finance_business_report(tests.biz('KY-LAUNDRY'), '2000-01-01', '2099-01-01')->>'status', 'no_operations',
  'F2 laundry shows no operations instead of invented figures');
select ok(tests.try_exec($$select public.finance_consolidated('2000-01-01', '2099-01-01')$$), 'F3 accountant reads the consolidated view');
select ok(not public.can_access_business(tests.biz('KY-RESTAURANT')), 'F4 accountant has no operational access');
select is((select count(*)::int from public.orders), 0, 'F5 accountant cannot browse restaurant orders');
reset role;

select tests.as_user(tests.u(7));
select ok(tests.try_exec($$select public.finance_summary(tests.biz('KY-RESTAURANT'), '2000-01-01', '2099-01-01')$$),
  'F6 investor reads summary figures');
select ok(not tests.try_exec($$select public.finance_business_report(tests.biz('KY-RESTAURANT'), '2000-01-01', '2099-01-01')$$),
  'F7 investor cannot read full reports');
select ok(public.finance_summary(tests.biz('KY-RESTAURANT'), '2000-01-01', '2099-01-01') ? 'estimate_note'
  and not (public.finance_summary(tests.biz('KY-RESTAURANT'), '2000-01-01', '2099-01-01') ? 'payments_received'),
  'F8 investor summary has totals and the estimate label only');
reset role;

-- ================================================================ disabled and membership-less accounts
select tests.as_user(tests.u(9));
select ok(not public.is_staff() and not public.can_access_business(tests.biz('KY-RESTAURANT')), 'D1 a disabled employee reaches no business');
select is((select count(*)::int from public.menu), 0, 'D2 a disabled employee reads nothing');
reset role;
select tests.as_user(tests.u(10));
select is(jsonb_array_length(public.my_access()->'businesses'), 0, 'D3 an account without membership sees no workspace');
reset role;

-- ================================================================ delegated administration
select tests.as_user(tests.u(2));
select ok(tests.try_exec(format($$select public.assign_membership(%L, %L, 'restaurant_cashier')$$, tests.u(10), tests.biz('KY-RESTAURANT'))),
  'A1 restaurant owner can add a cashier to the restaurant');
select ok(not tests.try_exec(format($$select public.assign_membership(%L, %L, 'laundry_worker')$$, tests.u(10), tests.biz('KY-LAUNDRY'))),
  'A2 restaurant owner cannot grant laundry roles');
select ok(not tests.try_exec(format($$select public.assign_membership(%L, null, 'group_accountant')$$, tests.u(10))),
  'A3 restaurant owner cannot grant group or finance roles');
select ok(not tests.try_exec(format($$select public.set_employee_active(%L, false)$$, tests.u(4))),
  'A4 restaurant owner cannot deactivate a laundry employee');
reset role;

-- ================================================================ revocation takes effect on the next request
select tests.as_user(tests.u(1));
select ok(tests.try_exec(format($$select public.revoke_membership(%L, 'test')$$, tests.membership(tests.u(8), 'laundry_manager'))),
  'R1 group owner revokes the laundry membership');
reset role;
select tests.as_user(tests.u(8));
select ok(not public.can_access_business(tests.biz('KY-LAUNDRY')) and public.can_access_business(tests.biz('KY-RESTAURANT')),
  'R2 the revoked business is closed; the other stays open');
reset role;
select tests.as_user(tests.u(1));
select ok(not tests.try_exec(format($$select public.revoke_membership(%L, 'self')$$, tests.membership(tests.u(1), 'group_owner'))),
  'R3 nobody can change their own access');
select ok(not tests.try_exec(format($$select public.assign_membership(%L, %L, 'restaurant_cashier')$$, tests.u(4), tests.biz('KY-LAUNDRY'))),
  'R4 a restaurant role cannot be granted in the laundry');
-- adding another business needs no new login infrastructure
select ok(tests.try_exec($$select public.admin_save_business(null, 'KY-TEST', 'P2 Test Business', '', 'other', null, null, null, null, null, true)$$),
  'N1 group owner adds a new business');
select ok(tests.try_exec($$select public.admin_create_role('test_staff', 'Test staff', 'business', 'other', '')$$)
  and tests.try_exec($$select public.admin_set_role_permissions('test_staff', array['business.access'])$$),
  'N2 and a role for it');
select ok(tests.try_exec(format($$select public.assign_membership(%L, %L, 'test_staff')$$, tests.u(10), tests.biz('KY-TEST'))),
  'N3 and gives an existing account access');
reset role;
select tests.as_user(tests.u(10));
select ok(public.can_access_business(tests.biz('KY-TEST')), 'N4 the same login reaches the new business');
reset role;

-- ================================================================ cross-business integrity
select ok(not tests.try_exec($$insert into public.payments (order_id, amount_halalas, payment_method, business_id, branch_id, created_at)
  values ('e2000000-0000-4000-8000-000000000001', 100, 'cash', tests.biz('KY-LAUNDRY'), null, 1)$$),
  'X1 a laundry payment cannot attach to a restaurant order');
insert into public.businesses (code, name, business_type) values ('KY-REST-2', 'P2 Second Restaurant', 'restaurant');
select ok(not tests.try_exec($$insert into public.payments (order_id, amount_halalas, payment_method, business_id, branch_id, created_at)
  values ('e2000000-0000-4000-8000-000000000001', 100, 'cash', tests.biz('KY-REST-2'), null, 1)$$),
  'X2 a payment of one restaurant cannot reference another restaurant''s order (composite key)');
select ok(not tests.try_exec($$update public.orders set business_id = tests.biz('KY-REST-2')
  where id = 'e2000000-0000-4000-8000-000000000001'$$), 'X3 a record cannot move to another business');

-- ================================================================ MFA for administration
update public.group_settings set require_admin_mfa = true;
select tests.as_user(tests.u(1), 'aal1');
select ok(not public.has_group_permission('group.users'), 'S1 administration needs the second factor when required');
select ok(public.has_group_permission('group.audit'), 'S2 non-sensitive reading still works');
reset role;
select tests.as_user(tests.u(1), 'aal2');
select ok(public.has_group_permission('group.users'), 'S3 with the second factor administration works');
reset role;
update public.group_settings set require_admin_mfa = false;

-- ================================================================ anonymous
select tests.as_anon();
select ok(not tests.try_exec($$select public.my_access()$$), 'Z1 anonymous visitors cannot call my_access');
select ok(not tests.try_exec($$select count(*) from public.businesses$$), 'Z2 anonymous visitors cannot read businesses');
reset role;

select * from finish();
rollback;
