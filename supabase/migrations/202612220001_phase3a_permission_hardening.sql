-- Phase 3A: permission hardening before the finance ledger.
--
-- 1. Owner powers in the restaurant are split into specific permissions (menu, refund request,
--    refund approval, refund payout, inventory items, shift closing, shift review).
-- 2. Delegation: a business manager can only grant roles inside their own scope (unchanged rule,
--    now also covers the new permissions; proven by tests).
-- 3. Group ownership (Group Owner, Super Admin) can only be granted by the service script and the
--    last active group owner cannot be revoked or deactivated.
-- 4. Ten finance permissions, each explicit.
-- 5. Investors and business accountants become per-business roles (any business type).
-- 6. Translated business names (Arabic, Malay), configurable, none invented.
-- 7. Deployment environment marker (local / staging / production) and a guard that keeps synthetic
--    test accounts out of production.
--
-- Additive: no existing row value changes. Existing people keep exactly the powers they had
-- (restaurant owners receive every new restaurant permission they effectively held before).

-- =====================================================================
-- 1. New permissions
-- =====================================================================

insert into public.permissions (code, scope, workspace, sensitive, description) values
  ('restaurant.menu',              'business', 'restaurant', false, 'Edit menu items, prices, photos and recipes'),
  ('restaurant.refund.request',    'business', 'restaurant', false, 'Request a refund for an order'),
  ('restaurant.refund.approve',    'business', 'restaurant', true,  'Approve or reject refunds and cancel paid group orders'),
  ('restaurant.refund.payout',     'business', 'restaurant', false, 'Pay out an approved refund and confirm terminal refunds'),
  ('restaurant.inventory.manage',  'business', 'restaurant', false, 'Create and edit stock items and costs'),
  ('restaurant.shift.close',       'business', 'restaurant', false, 'Close your own cashier shift'),
  ('restaurant.shift.review',      'business', 'restaurant', true,  'Review closed shifts and differences'),
  ('finance.expense.record',       'business', 'finance',    false, 'Record expenses'),
  ('finance.expense.approve',      'business', 'finance',    true,  'Approve expenses'),
  ('finance.journal.post',         'business', 'finance',    true,  'Post journal entries'),
  ('finance.adjustment.approve',   'business', 'finance',    true,  'Approve financial adjustments and reversals'),
  ('finance.payment.reconcile',    'business', 'finance',    false, 'Record settlement reports and reconcile payments'),
  ('finance.period.close',         'business', 'finance',    true,  'Close and reopen accounting periods'),
  ('finance.investor.manage',      'business', 'finance',    true,  'Manage investor agreements'),
  ('finance.distribution.approve', 'business', 'finance',    true,  'Approve profit distributions')
on conflict (code) do nothing;

-- Locked roles hold everything.
insert into public.role_permissions (role_id, permission_code)
select r.id, p.code from public.roles r cross join public.permissions p
where r.code in ('super_admin', 'group_owner')
on conflict do nothing;

-- Restaurant owners keep every power they had through restaurant.admin.
insert into public.role_permissions (role_id, permission_code)
select r.id, p.code from public.roles r
join unnest(array['restaurant.menu', 'restaurant.refund.request', 'restaurant.refund.approve',
                  'restaurant.refund.payout', 'restaurant.inventory.manage', 'restaurant.shift.close',
                  'restaurant.shift.review', 'finance.expense.record', 'finance.expense.approve',
                  'finance.payment.reconcile']) as p(code) on true
where r.code = 'restaurant_owner'
on conflict do nothing;

-- Cashiers and managers keep what selling allowed them before: request refunds, pay out an
-- approved refund from their own drawer, close their own shift. Managers cannot approve refunds
-- (owner's limit is 0 SAR until approved) and do not review shifts or edit the menu by default.
insert into public.role_permissions (role_id, permission_code)
select r.id, p.code from public.roles r
join unnest(array['restaurant.refund.request', 'restaurant.refund.payout', 'restaurant.shift.close']) as p(code) on true
where r.code in ('restaurant_cashier', 'restaurant_manager')
on conflict do nothing;

-- Accountants (group and business): record expenses, post journals, reconcile payments.
-- Approvals, period closing, investors and distributions stay with the group owner.
insert into public.role_permissions (role_id, permission_code)
select r.id, p.code from public.roles r
join unnest(array['finance.expense.record', 'finance.journal.post', 'finance.payment.reconcile']) as p(code) on true
where r.code in ('group_accountant', 'business_accountant')
on conflict do nothing;

-- =====================================================================
-- 2. Business roles that fit any business type (investor, accountant)
-- =====================================================================

alter table public.roles drop constraint if exists roles_scope_type;
alter table public.roles add constraint roles_scope_type check (scope = 'business' or business_type is null);

create or replace function public.guard_membership()
returns trigger language plpgsql set search_path = public as $$
declare
  r public.roles%rowtype;
  t text;
begin
  select * into r from public.roles where id = new.role_id;
  if r.scope = 'group' and new.business_id is not null then
    raise exception 'A group role is granted without a business';
  end if;
  if r.scope = 'business' then
    select business_type into t from public.businesses where id = new.business_id;
    -- a business role with no type fits every kind of business
    if t is null or (r.business_type is not null and t is distinct from r.business_type) then
      raise exception 'This role does not belong to that kind of business';
    end if;
  end if;
  if tg_op = 'UPDATE' and (new.user_id is distinct from old.user_id or new.role_id is distinct from old.role_id
      or new.business_id is distinct from old.business_id) then
    raise exception 'Revoke the membership and grant a new one instead';
  end if;
  return new;
end;
$$;

-- Investor: restricted to the businesses they are given (was group-wide). Only switched when
-- nobody holds the group-level investor role yet, so no existing access changes.
do $$
begin
  if not exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                 where r.code = 'investor' and m.active) then
    update public.roles set scope = 'business', business_type = null,
           name = 'Investor (restricted)',
           description = 'Financial summary of the one business the investor is given'
     where code = 'investor';
  end if;
  if not exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                 where r.code = 'business_accountant' and m.active) then
    update public.roles set business_type = null,
           description = 'Accountant for the one business they are given'
     where code = 'business_accountant';
  end if;
end;
$$;

-- =====================================================================
-- 3. Helper and patched restaurant functions
-- =====================================================================

create or replace function public.restaurant_can(p_permission text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_permission(public.restaurant_business_id(), p_permission);
$$;

-- Replace one exact piece of an existing function. Fails the migration if the piece is not found
-- exactly once, so a function that changed since Phase 2 is never patched blindly.
create or replace function pg_temp.patch_function(p_fn regprocedure, p_old text, p_new text)
returns void language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_fn);
  v_count int := (length(v_def) - length(replace(v_def, p_old, ''))) / greatest(length(p_old), 1);
begin
  if v_count <> 1 then
    raise exception 'patch_function: % expected 1 occurrence, found %', p_fn, v_count;
  end if;
  execute replace(v_def, p_old, p_new);
end;
$$;

select pg_temp.patch_function('public.request_refund_internal(uuid,uuid,integer,text,text,text,text)'::regprocedure,
  E'begin\n  if p_order_id is not null then',
  E'begin\n  if not public.restaurant_can(''restaurant.refund.request'') then\n    raise exception ''Refund request permission required'';\n  end if;\n  if p_order_id is not null then');
select pg_temp.patch_function('public.request_refund_internal(uuid,uuid,integer,text,text,text,text)'::regprocedure,
  'if public.is_owner() then', 'if public.restaurant_can(''restaurant.refund.approve'') then');

select pg_temp.patch_function('public.approve_refund(uuid,uuid)'::regprocedure,
  'if not public.is_owner() then raise exception ''Owner approval required''; end if;',
  'if not public.restaurant_can(''restaurant.refund.approve'') then raise exception ''Refund approval permission required''; end if;');
select pg_temp.patch_function('public.reject_refund(uuid,text)'::regprocedure,
  'if not public.is_owner() then raise exception ''Owner approval required''; end if;',
  'if not public.restaurant_can(''restaurant.refund.approve'') then raise exception ''Refund approval permission required''; end if;');
select pg_temp.patch_function('public.cancel_group_order(uuid,text)'::regprocedure,
  'if v_group.paid_halalas > 0 and not public.is_owner() then',
  'if v_group.paid_halalas > 0 and not public.restaurant_can(''restaurant.refund.approve'') then');
select pg_temp.patch_function('public.confirm_refund_settlement(uuid,text)'::regprocedure,
  E'begin\n  select * into v_ref from public.refunds where id = p_refund_id for update;',
  E'begin\n  if not public.restaurant_can(''restaurant.refund.payout'') then\n    raise exception ''Refund payout permission required'';\n  end if;\n  select * into v_ref from public.refunds where id = p_refund_id for update;');

select pg_temp.patch_function('public.close_shift(integer,text)'::regprocedure,
  'if not public.is_staff() then raise exception ''Not signed in''; end if;',
  'if not public.restaurant_can(''restaurant.shift.close'') then raise exception ''Shift closing permission required''; end if;');
select pg_temp.patch_function('public.review_shift(uuid,text)'::regprocedure,
  'if not public.is_owner() then raise exception ''Owner approval required''; end if;',
  'if not public.restaurant_can(''restaurant.shift.review'') then raise exception ''Shift review permission required''; end if;');

select pg_temp.patch_function('public.record_expense(text,text,integer,text,text,text,uuid)'::regprocedure,
  'if not public.is_owner() then raise exception ''Owner access required''; end if;',
  'if not public.restaurant_can(''finance.expense.record'') then raise exception ''Expense recording permission required''; end if;');
select pg_temp.patch_function('public.record_settlement_report(text,text,text,text,integer,integer,integer,integer,text,text,text,text)'::regprocedure,
  'if not public.is_owner() then raise exception ''Owner access required''; end if;',
  'if not public.restaurant_can(''finance.payment.reconcile'') then raise exception ''Reconciliation permission required''; end if;');
select pg_temp.patch_function('public.electronic_reconciliation(text,text)'::regprocedure,
  'if not public.is_owner() then raise exception ''Owner access required''; end if;',
  'if not public.restaurant_can(''finance.payment.reconcile'') then raise exception ''Reconciliation permission required''; end if;');
-- Financial report: financial access only (restaurant owners hold finance.reports).
select pg_temp.patch_function('public.restaurant_financial_report(text,text)'::regprocedure,
  'if not (public.is_owner() or public.has_permission(public.restaurant_business_id(), ''finance.reports'')) then',
  'if not public.has_permission(public.restaurant_business_id(), ''finance.reports'') then');

-- =====================================================================
-- 4. Policies that used the broad owner permission
-- =====================================================================

drop policy if exists menu_write on public.menu;
create policy menu_write on public.menu for all to authenticated
  using (public.has_permission(business_id, 'restaurant.menu'))
  with check (public.has_permission(business_id, 'restaurant.menu'));
drop policy if exists recipe_owner on public.recipes;
create policy recipe_owner on public.recipes for all to authenticated
  using (public.has_permission(business_id, 'restaurant.menu'))
  with check (public.has_permission(business_id, 'restaurant.menu'));
drop policy if exists recipe_ing_owner on public.recipe_ingredients;
create policy recipe_ing_owner on public.recipe_ingredients for all to authenticated
  using (public.has_permission(business_id, 'restaurant.menu'))
  with check (public.has_permission(business_id, 'restaurant.menu'));

drop policy if exists inv_insert on public.inventory;
create policy inv_insert on public.inventory for insert to authenticated
  with check (public.has_permission(business_id, 'restaurant.inventory.manage'));
drop policy if exists inv_update on public.inventory;
create policy inv_update on public.inventory for update to authenticated
  using (public.has_permission(business_id, 'restaurant.inventory.manage'))
  with check (public.has_permission(business_id, 'restaurant.inventory.manage'));

drop policy if exists expenses_select on public.expenses;
create policy expenses_select on public.expenses for select to authenticated
  using (public.has_permission(business_id, 'finance.expense.record')
         or public.has_permission(business_id, 'finance.reports'));

drop policy if exists settlement_select on public.settlement_reports;
create policy settlement_select on public.settlement_reports for select to authenticated
  using (public.has_permission(business_id, 'finance.payment.reconcile')
         or public.has_permission(business_id, 'finance.reports'));

drop policy if exists shifts_select on public.shifts;
create policy shifts_select on public.shifts for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin')
         or public.has_permission(business_id, 'restaurant.shift.review')
         or (cashier_id = auth.uid() and public.has_permission(business_id, 'restaurant.sell')));

drop policy if exists menu_images_write on storage.objects;
create policy menu_images_write on storage.objects for insert to authenticated
  with check (bucket_id = 'menu' and public.restaurant_can('restaurant.menu'));
drop policy if exists menu_images_update on storage.objects;
create policy menu_images_update on storage.objects for update to authenticated
  using (bucket_id = 'menu' and public.restaurant_can('restaurant.menu'));

-- =====================================================================
-- 5. Group ownership: only by the service script; the last owner stays
-- =====================================================================

create or replace function public.is_protected_role(p_role uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select code in ('group_owner', 'super_admin') from public.roles where id = p_role), false);
$$;

create or replace function public.can_grant_role(p_role uuid, p_business uuid)
returns boolean language sql stable security definer set search_path = public as $$
  -- Investors are appointed only by someone who manages investor agreements in that business.
  select not public.is_protected_role(p_role)
    and ((select code from public.roles where id = p_role) is distinct from 'investor'
         or public.has_permission(p_business, 'finance.investor.manage'))
    and case (select scope from public.roles where id = p_role)
    when 'group' then p_business is null and public.has_group_permission('group.users')
                      and public.caller_holds_role(p_role, null)
    when 'business' then p_business is not null
                      and (public.has_group_permission('group.users') or public.has_permission(p_business, 'business.users'))
                      and public.caller_holds_role(p_role, p_business)
    else false end;
$$;

-- Count of other active group owners (active account, active membership).
create or replace function public.other_group_owners(p_user uuid)
returns integer language sql stable security definer set search_path = public as $$
  select count(distinct m.user_id)::int
  from public.business_memberships m
  join public.roles r on r.id = m.role_id and r.code = 'group_owner'
  join public.profiles p on p.id = m.user_id and p.active
  where m.active and m.business_id is null and m.user_id <> p_user;
$$;

create or replace function public.guard_last_group_owner()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'business_memberships' then
    if old.active and not new.active and public.is_protected_role(old.role_id)
       and (select code from public.roles where id = old.role_id) = 'group_owner'
       and public.other_group_owners(old.user_id) = 0 then
      raise exception 'The last group owner cannot be removed';
    end if;
  else
    if old.active and not new.active
       and exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                   where m.user_id = old.id and m.active and r.code = 'group_owner')
       and public.other_group_owners(old.id) = 0 then
      raise exception 'The last group owner cannot be deactivated';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists business_memberships_last_owner on public.business_memberships;
create trigger business_memberships_last_owner before update on public.business_memberships
  for each row execute function public.guard_last_group_owner();
drop trigger if exists profiles_last_owner on public.profiles;
create trigger profiles_last_owner before update of active on public.profiles
  for each row execute function public.guard_last_group_owner();

-- Hard deletes of an owner's membership or profile are refused as well.
create or replace function public.guard_last_group_owner_delete()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'business_memberships' then
    if old.active and (select code from public.roles where id = old.role_id) = 'group_owner'
       and public.other_group_owners(old.user_id) = 0 then
      raise exception 'The last group owner cannot be removed';
    end if;
  elsif exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                where m.user_id = old.id and m.active and r.code = 'group_owner')
        and public.other_group_owners(old.id) = 0 then
    raise exception 'The last group owner cannot be deleted';
  end if;
  return old;
end;
$$;
drop trigger if exists business_memberships_last_owner_delete on public.business_memberships;
create trigger business_memberships_last_owner_delete before delete on public.business_memberships
  for each row execute function public.guard_last_group_owner_delete();
drop trigger if exists profiles_last_owner_delete on public.profiles;
create trigger profiles_last_owner_delete before delete on public.profiles
  for each row execute function public.guard_last_group_owner_delete();

-- The script grants ownership to one confirmed, active account. A second owner needs an explicit flag.
drop function if exists public.bootstrap_group_owner(text);
create or replace function public.bootstrap_group_owner(p_email text, p_allow_additional boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := (select id from public.profiles where lower(email) = lower(trim(p_email)) and active);
  v_id uuid;
begin
  if v_user is null then raise exception 'No active account with that email'; end if;
  if not p_allow_additional and public.other_group_owners(v_user) > 0 then
    raise exception 'A group owner already exists; pass p_allow_additional => true to add another';
  end if;
  v_id := public.service_grant_membership(v_user, null, 'group_owner');
  insert into public.audit_logs (action, message, actor_name, source, business_id, meta, created_at)
  values ('GROUP_OWNER_GRANTED', 'Group ownership granted by service script to ' || (select name from public.profiles where id = v_user),
          'system setup', 'admin', null, jsonb_build_object('user_id', v_user, 'membership_id', v_id), public.now_ms());
  return v_id;
end;
$$;

-- =====================================================================
-- 6. Translated business names
-- =====================================================================

alter table public.businesses add column if not exists name_ar text check (name_ar is null or length(name_ar) <= 160);
alter table public.businesses add column if not exists name_ms text check (name_ms is null or length(name_ms) <= 160);

create or replace function public.admin_set_business_names(p_id uuid, p_name_ar text, p_name_ms text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
begin
  if not (public.has_group_permission('group.businesses') or public.has_permission(p_id, 'business.settings')) then
    raise exception 'Business settings access required';
  end if;
  update public.businesses
     set name_ar = nullif(trim(coalesce(p_name_ar, '')), ''), name_ms = nullif(trim(coalesce(p_name_ms, '')), '')
   where id = p_id;
  if not found then raise exception 'Unknown business'; end if;
  perform public.write_group_audit('BUSINESS_NAMES_UPDATED', v_actor.name || ' updated translated names', p_id, '{}'::jsonb);
end;
$$;

-- my_access returns the translated names too.
select pg_temp.patch_function('public.my_access()'::regprocedure,
  'select b.id, b.code, b.name, b.business_type,',
  'select b.id, b.code, b.name, b.name_ar, b.name_ms, b.business_type,');

-- =====================================================================
-- 7. Deployment environment and synthetic-data guard
-- =====================================================================
-- Default is 'production' so a database that was never marked is treated as production.
-- Local databases are marked by supabase/seed.sql; staging by scripts/db/mark-environment.sql.

create table if not exists public.deployment_environment (
  id text primary key default 'env' check (id = 'env'),
  kind text not null default 'production' check (kind in ('local', 'staging', 'production')),
  marked_at bigint not null default public.now_ms()
);
insert into public.deployment_environment (id) values ('env') on conflict do nothing;
alter table public.deployment_environment enable row level security;

create or replace function public.app_environment()
returns text language sql stable security definer set search_path = public as $$
  select coalesce((select kind from public.deployment_environment where id = 'env'), 'production');
$$;

-- Synthetic test accounts (*.test domains) can never be created in production.
create or replace function public.guard_synthetic_account()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.app_environment() = 'production' and coalesce(new.email, '') ~* '@[^@]*\.(test|example|invalid)$' then
    raise exception 'Synthetic test accounts are not allowed in production';
  end if;
  return new;
end;
$$;
drop trigger if exists profiles_synthetic_guard on public.profiles;
create trigger profiles_synthetic_guard before insert or update of email on public.profiles
  for each row execute function public.guard_synthetic_account();

-- =====================================================================
-- 8. Grants (deny by default)
-- =====================================================================

revoke execute on function public.restaurant_can(text) from public, anon;
revoke execute on function public.is_protected_role(uuid) from public, anon, authenticated;
revoke execute on function public.other_group_owners(uuid) from public, anon, authenticated;
revoke execute on function public.guard_last_group_owner() from public, anon, authenticated;
revoke execute on function public.guard_last_group_owner_delete() from public, anon, authenticated;
revoke execute on function public.guard_synthetic_account() from public, anon, authenticated;
revoke execute on function public.bootstrap_group_owner(text, boolean) from public, anon, authenticated;
revoke execute on function public.admin_set_business_names(uuid, text, text) from public, anon;
revoke execute on function public.app_environment() from public, anon;
revoke all on public.deployment_environment from public, anon, authenticated;

grant execute on function public.restaurant_can(text) to authenticated;
grant execute on function public.admin_set_business_names(uuid, text, text) to authenticated;
grant execute on function public.app_environment() to authenticated;
grant execute on function public.bootstrap_group_owner(text, boolean) to service_role;
grant all on public.deployment_environment to service_role;
grant execute on all functions in schema public to service_role;
