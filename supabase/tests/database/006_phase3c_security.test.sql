-- Phase 3C security (pgTAP). Synthetic data only; everything is rolled back at the end.
begin;
create extension if not exists pgtap with schema extensions;
select plan(25);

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
create or replace function tests.u(p_n int) returns uuid language sql as $$
  select ('a6000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
grant execute on all functions in schema tests to anon, authenticated;

--  1 group owner  2 restaurant cashier (main)  3 cashier limited to branch B2  4 restaurant accountant
insert into auth.users (id, email) select tests.u(n), 'p3c-' || n || '@test.invalid' from generate_series(1, 4) n;
update public.profiles set active = true where id in (select tests.u(n) from generate_series(1, 4) n);
insert into public.business_memberships (user_id, business_id, role_id)
select tests.u(1), null, id from public.roles where code = 'group_owner';
select public.service_grant_membership(tests.u(2), 'KY-RESTAURANT', 'restaurant_cashier');
select public.service_grant_membership(tests.u(4), 'KY-RESTAURANT', 'business_accountant');
insert into public.branches (id, business_id, code, name)
select 'b6000000-0000-4000-8000-000000000002', id, 'P3C-B2', 'P3C second branch' from public.businesses where code = 'KY-RESTAURANT';
insert into public.business_memberships (user_id, business_id, branch_id, role_id)
select tests.u(3), b.id, 'b6000000-0000-4000-8000-000000000002', r.id
from public.businesses b, public.roles r where b.code = 'KY-RESTAURANT' and r.code = 'restaurant_cashier';
insert into public.legal_entities (id, name, legal_name_en) values ('c6000000-0000-4000-8000-000000000001', 'P3C Entity', 'P3C Entity (test)');
update public.businesses set legal_entity_id = 'c6000000-0000-4000-8000-000000000001' where code = 'KY-RESTAURANT';

-- ================================================================ A. audit log integrity
insert into public.audit_logs (action, message) values ('P3C_TEST', 'first'), ('P3C_TEST', 'second');
select ok((select count(*) from public.audit_logs where action = 'P3C_TEST' and chain_seq is not null and row_hash ~ '^[0-9a-f]{64}$') = 2,
  'A1 every new audit row is chained with a SHA-256 hash');
select is((select prev_hash from public.audit_logs where action = 'P3C_TEST' and message = 'second'),
          (select row_hash from public.audit_logs where action = 'P3C_TEST' and message = 'first'), 'A2 each row links to the previous one');
select is(tests.error_of($$update public.audit_logs set message = 'changed' where action = 'P3C_TEST'$$), 'Audit logs cannot be changed',
  'A3 not even the database owner can edit an audit row');
select is(tests.error_of($$delete from public.audit_logs where action = 'P3C_TEST'$$), 'Audit logs cannot be changed', 'A4 or delete one');
select is(tests.error_of($$truncate public.audit_logs$$), 'Audit logs cannot be changed', 'A5 or empty the table');
select ok(not has_table_privilege('authenticated', 'public.audit_logs', 'update') and not has_table_privilege('authenticated', 'public.audit_logs', 'delete')
  and not has_table_privilege('authenticated', 'public.audit_logs', 'truncate') and not has_table_privilege('anon', 'public.audit_logs', 'select'),
  'A6 clients hold no update, delete or truncate right; anon holds nothing');
select tests.as_user(tests.u(1));
select ok((public.audit_verify_chain()->>'ok')::boolean, 'A7 the group owner can verify the chain and it is intact');
reset role;
select tests.as_user(tests.u(2));
select is(tests.error_of('select public.audit_verify_chain()'), 'Audit permission required', 'A8 a cashier cannot run the verification');
reset role;
-- Simulate tampering by someone with direct database access who disables the protection.
alter table public.audit_logs disable trigger audit_logs_no_update;
update public.audit_logs set message = 'tampered' where action = 'P3C_TEST' and message = 'first';
alter table public.audit_logs enable trigger audit_logs_no_update;
select tests.as_user(tests.u(1));
select ok(not (public.audit_verify_chain()->>'ok')::boolean and public.audit_verify_chain()->>'first_broken_seq' is not null,
  'A9 a row edited behind the triggers is detected and its position reported');
reset role;

-- ================================================================ B. branch-level authorization
insert into public.orders (id, business_id, branch_id, order_number, date_key, idempotency_key)
select 'd6000000-0000-4000-8000-000000000001', b.id, (select id from public.branches where business_id = b.id and code = 'MAIN'),
  'S-P3C-1', '2026-12-28', 'p3c-order-main'
from public.businesses b where b.code = 'KY-RESTAURANT';
select tests.as_user(tests.u(2));
select ok(exists (select 1 from public.orders where id = 'd6000000-0000-4000-8000-000000000001'), 'B1 a business-wide cashier sees the main branch');
reset role;
select tests.as_user(tests.u(3));
select ok(not exists (select 1 from public.orders where id = 'd6000000-0000-4000-8000-000000000001'), 'B2 a cashier limited to branch B2 does not see the main branch');
select ok(public.branch_covered((select id from public.businesses where code = 'KY-RESTAURANT'), 'b6000000-0000-4000-8000-000000000002'),
  'B3 the branch cashier is covered for their own branch');
reset role;
select is(tests.error_of(format($$select set_config('request.jwt.claim.sub', %L, true);
  insert into public.shifts (business_id, branch_id, cashier_id, opened_at, created_at)
  select b.id, (select id from public.branches where business_id = b.id and code = 'MAIN'), %L, 1, 1 from public.businesses b where b.code = 'KY-RESTAURANT'$$,
  tests.u(3), tests.u(3))), 'Your access is limited to another branch', 'B4 work cannot be recorded in a branch the person is not assigned to');
select set_config('request.jwt.claim.sub', '', true);
select is(tests.error_of(format($$insert into public.business_memberships (user_id, business_id, branch_id, role_id)
  select %L, b.id, 'b6000000-0000-4000-8000-000000000002', r.id from public.businesses b, public.roles r
  where b.code = 'KY-RESTAURANT' and r.code = 'business_accountant'$$, tests.u(4))),
  'Finance and administration roles cannot be limited to one branch', 'B5 finance roles are never branch-limited');
select is(tests.error_of(format($$insert into public.business_memberships (user_id, business_id, branch_id, role_id)
  select %L, b.id, 'b6000000-0000-4000-8000-000000000002', r.id from public.businesses b, public.roles r
  where b.code = 'KY-LAUNDRY' and r.code = 'laundry_worker'$$, tests.u(4))),
  'The branch must belong to the business of the membership', 'B6 a branch of another business is refused');
select is(tests.error_of($$insert into public.role_permissions (role_id, permission_code)
  select id, 'finance.reports' from public.roles where code = 'restaurant_cashier'$$),
  'This role is used by branch-limited memberships; finance and administration powers cannot be added to it',
  'B7 finance powers cannot be added to a role used by branch-limited people');

-- ================================================================ C. server-side financial authorization (every finance function)
create temp table p3c_sweep (fn text, outcome text);
grant all on p3c_sweep to authenticated;
select tests.as_user(tests.u(2));
do $$
declare
  f record; v_args text; v_res text;
  v_ent uuid := 'c6000000-0000-4000-8000-000000000001';
  v_biz uuid := (select id from public.businesses where code = 'KY-RESTAURANT');
begin
  for f in select p.proname, p.proargtypes from pg_proc p
           where p.pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')
             and (p.proname like 'ledger%' or p.proname like 'finance%' or p.proname in ('record_security_deposit', 'return_security_deposit',
                  'record_bank_deposit', 'save_investor_agreement', 'propose_distribution', 'decide_distribution', 'decide_expense',
                  'save_finance_settings', 'attach_expense_evidence', 'record_settlement_report', 'create_purchase', 'record_supplier_payment',
                  'audit_verify_chain', 'mfa_readiness'))
             and p.proname not in ('ledger_entity_can', 'ledger_entity_visible', 'ledger_my_entities') loop
    select string_agg(case when t = 'uuid'::regtype then quote_literal(case when i = 1 then v_ent else v_biz end) || '::uuid'
                           else 'null::' || format_type(t, null) end, ', ' order by i)
      into v_args from unnest(f.proargtypes::oid[]) with ordinality as a(t, i);
    begin
      execute format('select (public.%I(%s))::text', f.proname, coalesce(v_args, '')) into v_res;
      insert into p3c_sweep values (f.proname, 'returned');
    exception when others then
      insert into p3c_sweep values (f.proname, 'refused');
    end;
  end loop;
end $$;
reset role;
select ok((select count(*) from p3c_sweep) >= 45, 'C1 the sweep covered every finance function granted to signed-in users');
select is((select string_agg(fn, ', ') from p3c_sweep where outcome = 'returned'), null,
  'C2 a cashier gets nothing back from any finance function: each one refuses');
select tests.as_user(tests.u(2));
select is(public.ledger_my_entities()->'entities', '[]'::jsonb, 'C3 the finance entity list is empty for a cashier');
select ok(not public.ledger_entity_visible('c6000000-0000-4000-8000-000000000001'), 'C4 the legal entity is not visible to a cashier');
reset role;
select ok(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
  and p.prosecdef and p.proname not in ('is_staff', 'is_owner')), 'C5 no security-definer function in public is executable by anon');

-- ================================================================ D. MFA readiness
select tests.as_user(tests.u(1));
select ok(public.mfa_readiness()->'people' @> jsonb_build_array(jsonb_build_object('user_id', tests.u(1), 'verified_factors', 0)),
  'D1 the group owner is listed as holding sensitive powers without a second factor');
reset role;
select tests.as_user(tests.u(4));
select is(tests.error_of('select public.mfa_readiness()'), 'Security permission required', 'D2 only security administrators see the report');
reset role;
update public.group_settings set require_admin_mfa = true where id = 'group';
select tests.as_user(tests.u(1), 'aal1');
select is(tests.error_of($$select public.ledger_save_entity_settings('c6000000-0000-4000-8000-000000000001', 'registered', 'monthly', null)$$),
  'Period closing permission required for this legal entity', 'D3 with MFA required, a password-only session of the owner cannot change accounting settings');
reset role;
select tests.as_user(tests.u(1), 'aal2');
select is(tests.error_of($$select public.ledger_save_entity_settings('c6000000-0000-4000-8000-000000000001', 'registered', 'monthly', null)$$),
  null, 'D4 after the second factor the same change is allowed');
reset role;

select * from finish();
rollback;
