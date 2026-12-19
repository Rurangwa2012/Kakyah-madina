-- Phase 2: Kak Yah Group central administration.
--
-- Adds the group layer on top of the restaurant system:
--   legal entities, businesses, branches, permissions, roles, role permissions,
--   business memberships, group settings, shared rate limits.
-- Every existing restaurant row is assigned to KY-RESTAURANT and its main branch
-- through column defaults (no row is rewritten by an UPDATE, so no existing value changes).
-- Access to restaurant data now comes from explicit memberships, checked in the database.
--
-- Compatible with the Phase 1B app: is_staff(), is_owner() and every existing function
-- keep their signatures; existing active staff receive the matching restaurant role.
-- Additive only. Never run 202609200000_baseline_schema.sql in production.

-- =====================================================================
-- 1. Registry tables
-- =====================================================================

create table if not exists public.legal_entities (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 1 and 200),
  legal_name_en text,
  legal_name_ar text,
  commercial_registration text,
  vat_registered boolean not null default false,
  vat_number text,
  country text not null default 'SA',
  address text,
  notes text,
  active boolean not null default true,
  created_at bigint not null default public.now_ms(),
  updated_at bigint not null default public.now_ms(),
  constraint legal_entities_vat_number check (vat_number is null or vat_number ~ '^[0-9]{15}$')
);
-- No legal entity is seeded: registration details come from the owner, never invented.

create table if not exists public.businesses (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z0-9][A-Z0-9-]{1,31}$'),
  name text not null check (length(trim(name)) between 1 and 200),
  description text not null default '',
  business_type text not null check (business_type in ('restaurant', 'catering', 'laundry', 'other')),
  legal_entity_id uuid references public.legal_entities(id),
  logo_path text,
  contact_phone text,
  contact_email text,
  address text,
  operating_hours jsonb not null default '{}'::jsonb,
  settings jsonb not null default '{}'::jsonb,
  active boolean not null default true,
  sort_order integer not null default 0,
  created_at bigint not null default public.now_ms(),
  updated_at bigint not null default public.now_ms()
);

insert into public.businesses (code, name, business_type, description, sort_order) values
  ('KY-RESTAURANT', 'Kak Yah Nasi Kandar Restaurant', 'restaurant', '', 10),
  ('KY-CATERING', 'Kak Yah Catering', 'catering', '', 20),
  ('KY-LAUNDRY', 'Kak Yah Laundry', 'laundry', '', 30)
on conflict (code) do nothing;

create table if not exists public.branches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  code text not null check (code ~ '^[A-Z0-9][A-Z0-9-]{0,31}$'),
  name text not null check (length(trim(name)) between 1 and 200),
  address text,
  phone text,
  operating_hours jsonb not null default '{}'::jsonb,
  active boolean not null default true,
  created_at bigint not null default public.now_ms(),
  updated_at bigint not null default public.now_ms(),
  unique (business_id, code),
  unique (id, business_id)
);

insert into public.branches (business_id, code, name)
select id, 'MAIN', 'Main branch' from public.businesses where code = 'KY-RESTAURANT'
on conflict (business_id, code) do nothing;

create table if not exists public.permissions (
  code text primary key check (code ~ '^[a-z_]+\.[a-z_.]+$'),
  scope text not null check (scope in ('group', 'business')),
  workspace text not null check (workspace in ('admin', 'restaurant', 'catering', 'laundry', 'finance', 'any')),
  sensitive boolean not null default false,
  description text not null default ''
);

create table if not exists public.roles (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z][a-z0-9_]{1,40}$'),
  name text not null,
  scope text not null check (scope in ('group', 'business')),
  business_type text check (business_type in ('restaurant', 'catering', 'laundry', 'other')),
  description text not null default '',
  is_system boolean not null default false,
  active boolean not null default true,
  created_at bigint not null default public.now_ms(),
  constraint roles_scope_type check ((scope = 'group') = (business_type is null))
);

create table if not exists public.role_permissions (
  role_id uuid not null references public.roles(id) on delete cascade,
  permission_code text not null references public.permissions(code),
  primary key (role_id, permission_code)
);

create table if not exists public.business_memberships (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  business_id uuid references public.businesses(id),
  branch_id uuid,
  role_id uuid not null references public.roles(id),
  active boolean not null default true,
  granted_by uuid,
  granted_by_name text,
  granted_at bigint not null default public.now_ms(),
  revoked_by uuid,
  revoked_at bigint,
  revoke_reason text,
  foreign key (branch_id, business_id) references public.branches(id, business_id)
);
create unique index if not exists business_memberships_one_active
  on public.business_memberships (user_id, coalesce(business_id, '00000000-0000-0000-0000-000000000000'::uuid), role_id)
  where active;
create index if not exists business_memberships_user on public.business_memberships (user_id) where active;
create index if not exists business_memberships_business on public.business_memberships (business_id) where active;

create table if not exists public.group_settings (
  id text primary key default 'group' check (id = 'group'),
  group_name text not null default 'Kak Yah Group',
  require_admin_mfa boolean not null default false,
  updated_at bigint not null default public.now_ms()
);
insert into public.group_settings (id, require_admin_mfa)
select 'group', coalesce((select require_owner_mfa from public.settings where id = 'restaurant'), false)
on conflict (id) do nothing;

-- Shared rate limits for the server routes (replaces per-server memory).
create table if not exists public.rate_limits (
  key text primary key,
  window_start bigint not null,
  hits integer not null
);

-- =====================================================================
-- 2. Permission catalogue and system roles
-- =====================================================================

insert into public.permissions (code, scope, workspace, sensitive, description) values
  ('group.businesses', 'group', 'admin', true, 'Create and configure businesses, branches, legal entities and group settings'),
  ('group.users', 'group', 'admin', true, 'Create employees, activate or deactivate accounts, assign memberships in any business'),
  ('group.roles', 'group', 'admin', true, 'Create roles and change role permissions'),
  ('group.audit', 'group', 'admin', false, 'Read activity logs of the whole group'),
  ('group.security', 'group', 'admin', true, 'Change group security settings'),
  ('finance.consolidated', 'group', 'finance', false, 'Read consolidated group financial reports'),
  ('business.access', 'business', 'any', false, 'Enter the business workspace'),
  ('business.users', 'business', 'admin', true, 'Manage the team of this business'),
  ('business.settings', 'business', 'admin', true, 'Edit this business profile and branches'),
  ('business.audit', 'business', 'admin', false, 'Read activity logs of this business'),
  ('finance.reports', 'business', 'finance', false, 'Read full financial reports of this business'),
  ('finance.summary', 'business', 'finance', false, 'Read summary financial figures only (restricted read-only)'),
  ('restaurant.sell', 'business', 'restaurant', false, 'POS, own shift, group orders, refund requests'),
  ('restaurant.inventory', 'business', 'restaurant', false, 'Stock counts and stock movements'),
  ('restaurant.kitchen', 'business', 'restaurant', false, 'Kitchen view (production tools arrive in Phase 4)'),
  ('restaurant.admin', 'business', 'restaurant', true, 'Restaurant owner powers: approvals, menu, purchases, expenses, reports, settings'),
  ('catering.manage', 'business', 'catering', false, 'Manage catering (operations arrive in Phase 5)'),
  ('catering.operate', 'business', 'catering', false, 'Catering staff tasks (Phase 5)'),
  ('laundry.manage', 'business', 'laundry', false, 'Manage laundry (operations arrive in Phase 6)'),
  ('laundry.reception', 'business', 'laundry', false, 'Laundry reception (Phase 6)'),
  ('laundry.operate', 'business', 'laundry', false, 'Laundry processing (Phase 6)')
on conflict (code) do nothing;

insert into public.roles (code, name, scope, business_type, description, is_system) values
  ('super_admin', 'Super Administrator', 'group', null, 'Full access to every business and to administration', true),
  ('group_owner', 'Group Owner', 'group', null, 'Owner of Kak Yah Group: full access, granted deliberately', true),
  ('group_accountant', 'Accountant', 'group', null, 'Financial reports of every business; no operations', true),
  ('auditor', 'Auditor', 'group', null, 'Read activity logs and financial reports; no changes', true),
  ('financial_reviewer', 'Authorized Financial Reviewer', 'group', null, 'Read financial reports of every business', true),
  ('investor', 'Investor (restricted)', 'group', null, 'Summary financial figures only, read-only', true),
  ('restaurant_owner', 'Restaurant Owner', 'business', 'restaurant', 'Existing owner powers in the restaurant', true),
  ('restaurant_manager', 'Restaurant Manager', 'business', 'restaurant', 'Sells, manages stock; refunds still need owner approval', true),
  ('restaurant_cashier', 'Restaurant Cashier', 'business', 'restaurant', 'POS, own shift, group orders, refund requests', true),
  ('chef', 'Chef', 'business', 'restaurant', 'Kitchen and stock (kitchen tools in Phase 4)', true),
  ('kitchen_employee', 'Kitchen Employee', 'business', 'restaurant', 'Kitchen view (Phase 4)', true),
  ('catering_manager', 'Catering Manager', 'business', 'catering', 'Manages catering (Phase 5)', true),
  ('catering_employee', 'Catering Employee', 'business', 'catering', 'Catering staff (Phase 5)', true),
  ('production_employee', 'Production Employee', 'business', 'catering', 'Catering production (Phase 5)', true),
  ('laundry_manager', 'Laundry Manager', 'business', 'laundry', 'Manages laundry (Phase 6)', true),
  ('laundry_receptionist', 'Laundry Receptionist', 'business', 'laundry', 'Laundry reception (Phase 6)', true),
  ('laundry_worker', 'Laundry Worker', 'business', 'laundry', 'Laundry processing (Phase 6)', true),
  ('business_accountant', 'Business Accountant', 'business', 'restaurant', 'Financial reports of the restaurant only', true)
on conflict (code) do nothing;

insert into public.role_permissions (role_id, permission_code)
select r.id, p.code
from public.roles r
join public.permissions p on (
  -- full access roles: every permission
  r.code in ('super_admin', 'group_owner')
  or (r.code = 'group_accountant' and p.code in ('finance.consolidated', 'finance.reports', 'finance.summary'))
  or (r.code = 'auditor' and p.code in ('group.audit', 'business.audit', 'finance.reports', 'finance.summary', 'finance.consolidated'))
  or (r.code = 'financial_reviewer' and p.code in ('finance.reports', 'finance.summary', 'finance.consolidated'))
  or (r.code = 'investor' and p.code in ('finance.summary'))
  or (r.code = 'restaurant_owner' and p.code in ('business.access', 'business.users', 'business.settings', 'business.audit',
        'finance.reports', 'finance.summary', 'restaurant.sell', 'restaurant.inventory', 'restaurant.kitchen', 'restaurant.admin'))
  or (r.code = 'restaurant_manager' and p.code in ('business.access', 'restaurant.sell', 'restaurant.inventory', 'restaurant.kitchen'))
  or (r.code = 'restaurant_cashier' and p.code in ('business.access', 'restaurant.sell'))
  or (r.code = 'chef' and p.code in ('business.access', 'restaurant.kitchen', 'restaurant.inventory'))
  or (r.code = 'kitchen_employee' and p.code in ('business.access', 'restaurant.kitchen'))
  or (r.code = 'catering_manager' and p.code in ('business.access', 'catering.manage', 'catering.operate'))
  or (r.code in ('catering_employee', 'production_employee') and p.code in ('business.access', 'catering.operate'))
  or (r.code = 'laundry_manager' and p.code in ('business.access', 'laundry.manage', 'laundry.reception', 'laundry.operate'))
  or (r.code = 'laundry_receptionist' and p.code in ('business.access', 'laundry.reception'))
  or (r.code = 'laundry_worker' and p.code in ('business.access', 'laundry.operate'))
  or (r.code = 'business_accountant' and p.code in ('finance.reports', 'finance.summary'))
)
on conflict do nothing;

-- =====================================================================
-- 3. Lookup helpers
-- =====================================================================

create or replace function public.restaurant_business_id()
returns uuid language sql stable security definer set search_path = public as $$
  select id from public.businesses where code = 'KY-RESTAURANT';
$$;

create or replace function public.restaurant_main_branch_id()
returns uuid language sql stable security definer set search_path = public as $$
  select b.id from public.branches b join public.businesses x on x.id = b.business_id
  where x.code = 'KY-RESTAURANT' and b.code = 'MAIN';
$$;

-- Sensitive (administrative) permissions need the second factor when MFA is required.
create or replace function public.admin_mfa_ok()
returns boolean language sql stable security definer set search_path = public as $$
  select public.current_aal() = 'aal2'
    or not (coalesce((select s.require_owner_mfa from public.settings s where s.id = 'restaurant'), false)
            or coalesce((select g.require_admin_mfa from public.group_settings g where g.id = 'group'), false));
$$;

-- The core check. p_business null = a group-level permission.
-- A group-scope membership grants its permissions in every active business;
-- a business-scope membership only in its own business.
create or replace function public.has_permission(p_business uuid, p_permission text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
      select 1
      from public.profiles p
      join public.business_memberships m on m.user_id = p.id and m.active
      join public.roles r on r.id = m.role_id and r.active
      join public.role_permissions rp on rp.role_id = r.id and rp.permission_code = p_permission
      where p.id = auth.uid() and p.active
        and (m.business_id is null or m.business_id = p_business)
    )
    and (p_business is null or exists (select 1 from public.businesses b where b.id = p_business and b.active))
    and (not coalesce((select sensitive from public.permissions where code = p_permission), true)
         or public.admin_mfa_ok());
$$;

create or replace function public.has_group_permission(p_permission text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_permission(null, p_permission);
$$;

create or replace function public.can_access_business(p_business uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_permission(p_business, 'business.access');
$$;

-- A business is visible (name, branches) to anyone with a membership in it,
-- any group-level membership, or financial access to it.
create or replace function public.can_see_business(p_business uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles p
    join public.business_memberships m on m.user_id = p.id and m.active
    join public.roles r on r.id = m.role_id and r.active
    where p.id = auth.uid() and p.active and (m.business_id is null or m.business_id = p_business)
  );
$$;

-- Existing helpers keep their names; they now mean "has this restaurant permission".
create or replace function public.is_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_permission(public.restaurant_business_id(), 'restaurant.sell');
$$;

create or replace function public.is_owner()
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_permission(public.restaurant_business_id(), 'restaurant.admin');
$$;

create or replace function public.has_inventory_access()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_owner()
    or public.has_permission(public.restaurant_business_id(), 'restaurant.inventory')
    or (public.is_staff() and exists (
          select 1 from public.profiles where id = auth.uid() and active and inventory_access));
$$;

create or replace function public.active_staff()
returns public.profiles language plpgsql stable security definer set search_path = public as $$
declare
  v_prof public.profiles%rowtype;
begin
  select * into v_prof from public.profiles where id = auth.uid() and active = true;
  if v_prof.id is null or not public.is_staff() then raise exception 'Staff profile required'; end if;
  return v_prof;
end;
$$;

-- Can the caller manage this person's account? Group user admins can manage anyone;
-- a business team manager only people whose every active membership is in a business they manage.
create or replace function public.can_manage_profile(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_user is distinct from auth.uid() and (
    public.has_group_permission('group.users')
    or (
      exists (select 1 from public.business_memberships m where m.user_id = p_user and m.active)
      and not exists (
        select 1 from public.business_memberships m
        where m.user_id = p_user and m.active
          and (m.business_id is null or not public.has_permission(m.business_id, 'business.users')))
    )
  );
$$;

-- =====================================================================
-- 4. Business and branch columns on every restaurant table
-- =====================================================================
-- Defaults fill existing rows without rewriting them (no UPDATE, no trigger runs,
-- no existing value changes). New rows written by the restaurant functions get the
-- restaurant and its main branch.

do $$
declare
  t text;
begin
  foreach t in array array[
    'orders', 'group_orders', 'payments', 'refunds', 'receipts', 'shifts', 'cash_movements',
    'expenses', 'inventory', 'stock_movements', 'stock_counts', 'suppliers', 'purchases',
    'purchase_items', 'supplier_payments', 'menu', 'recipes', 'recipe_ingredients',
    'buffet_tracking', 'settlement_reports', 'settings', 'counters', 'terminals', 'daily_summaries'
  ] loop
    execute format(
      'alter table public.%I add column if not exists business_id uuid not null default public.restaurant_business_id() references public.businesses(id)', t);
    execute format('create index if not exists %I on public.%I (business_id)', t || '_business_idx', t);
  end loop;

  foreach t in array array[
    'orders', 'group_orders', 'payments', 'refunds', 'shifts', 'cash_movements', 'expenses',
    'terminals', 'settlement_reports'
  ] loop
    execute format(
      'alter table public.%I add column if not exists branch_id uuid default public.restaurant_main_branch_id()', t);
    execute format(
      'alter table public.%I add constraint %I foreign key (branch_id, business_id) references public.branches(id, business_id)',
      t, t || '_branch_business_fk');
  end loop;
end $$;

-- Activity logs: group-level actions have no business.
alter table public.audit_logs add column if not exists business_id uuid default public.restaurant_business_id()
  references public.businesses(id);
alter table public.audit_logs alter column business_id drop default;
create index if not exists audit_logs_business_idx on public.audit_logs (business_id, created_at desc);

-- One settings row per business.
alter table public.settings add constraint settings_business_unique unique (business_id);

-- =====================================================================
-- 5. Same-business parent/child integrity (composite foreign keys)
-- =====================================================================

do $$
declare
  t text;
begin
  foreach t in array array['orders', 'group_orders', 'shifts', 'refunds', 'suppliers', 'purchases',
                           'inventory', 'menu', 'recipes'] loop
    execute format('alter table public.%I add constraint %I unique (id, business_id)', t, t || '_id_business_key');
  end loop;
end $$;

alter table public.payments
  add constraint payments_order_same_business foreign key (order_id, business_id) references public.orders(id, business_id),
  add constraint payments_group_same_business foreign key (group_order_id, business_id) references public.group_orders(id, business_id),
  add constraint payments_shift_same_business foreign key (shift_id, business_id) references public.shifts(id, business_id),
  add constraint payments_refund_same_business foreign key (refund_id, business_id) references public.refunds(id, business_id);
alter table public.refunds
  add constraint refunds_order_same_business foreign key (original_order_id, business_id) references public.orders(id, business_id),
  add constraint refunds_group_same_business foreign key (group_order_id, business_id) references public.group_orders(id, business_id),
  add constraint refunds_shift_same_business foreign key (paid_shift_id, business_id) references public.shifts(id, business_id);
alter table public.cash_movements
  add constraint cash_movements_shift_same_business foreign key (shift_id, business_id) references public.shifts(id, business_id);
alter table public.expenses
  add constraint expenses_shift_same_business foreign key (shift_id, business_id) references public.shifts(id, business_id);
alter table public.orders
  add constraint orders_shift_same_business foreign key (shift_id, business_id) references public.shifts(id, business_id) not valid;
alter table public.group_orders
  add constraint group_orders_shift_same_business foreign key (shift_id, business_id) references public.shifts(id, business_id) not valid;
alter table public.stock_counts
  add constraint stock_counts_inventory_same_business foreign key (inventory_id, business_id) references public.inventory(id, business_id);
alter table public.purchases
  add constraint purchases_supplier_same_business foreign key (supplier_id, business_id) references public.suppliers(id, business_id);
alter table public.purchase_items
  add constraint purchase_items_purchase_same_business foreign key (purchase_id, business_id)
    references public.purchases(id, business_id) on delete cascade,
  add constraint purchase_items_inventory_same_business foreign key (inventory_id, business_id) references public.inventory(id, business_id);
alter table public.supplier_payments
  add constraint supplier_payments_purchase_same_business foreign key (purchase_id, business_id) references public.purchases(id, business_id),
  add constraint supplier_payments_supplier_same_business foreign key (supplier_id, business_id) references public.suppliers(id, business_id);
alter table public.recipes
  add constraint recipes_menu_same_business foreign key (menu_id, business_id) references public.menu(id, business_id);
alter table public.recipe_ingredients
  add constraint recipe_ingredients_recipe_same_business foreign key (recipe_id, business_id)
    references public.recipes(id, business_id) on delete cascade,
  add constraint recipe_ingredients_inventory_same_business foreign key (inventory_id, business_id) references public.inventory(id, business_id);
alter table public.stock_movements
  add constraint stock_movements_inventory_same_business foreign key (inventory_id, business_id)
    references public.inventory(id, business_id) not valid;

-- The composite keys above replace the single-column ones (same check plus same business).
-- Keeping both would make API embeds such as refunds -> orders ambiguous.
alter table public.payments drop constraint if exists payments_order_id_fkey,
  drop constraint if exists payments_group_order_id_fkey,
  drop constraint if exists payments_shift_id_fkey,
  drop constraint if exists payments_refund_id_fkey;
alter table public.refunds drop constraint if exists refunds_original_order_id_fkey,
  drop constraint if exists refunds_group_order_id_fkey,
  drop constraint if exists refunds_paid_shift_id_fkey;
alter table public.cash_movements drop constraint if exists cash_movements_shift_id_fkey;
alter table public.expenses drop constraint if exists expenses_shift_id_fkey;
alter table public.stock_counts drop constraint if exists stock_counts_inventory_id_fkey;
alter table public.purchases drop constraint if exists purchases_supplier_id_fkey;
alter table public.purchase_items drop constraint if exists purchase_items_purchase_id_fkey,
  drop constraint if exists purchase_items_inventory_id_fkey;
alter table public.supplier_payments drop constraint if exists supplier_payments_purchase_id_fkey,
  drop constraint if exists supplier_payments_supplier_id_fkey;
alter table public.recipes drop constraint if exists recipes_menu_id_fkey;
alter table public.recipe_ingredients drop constraint if exists recipe_ingredients_recipe_id_fkey,
  drop constraint if exists recipe_ingredients_inventory_id_fkey;

-- orders.shift_id, group_orders.shift_id and stock_movements.inventory_id had no foreign key before
-- (history may reference deleted rows); the new checks apply to new rows only (NOT VALID).

-- A row never moves to another business, and restaurant tables only hold restaurant businesses.
create or replace function public.guard_business_column()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.business_id is distinct from old.business_id then
    raise exception 'A record cannot be moved to another business';
  end if;
  if tg_op = 'INSERT' and not exists (
      select 1 from public.businesses b where b.id = new.business_id and b.business_type = 'restaurant') then
    raise exception 'Restaurant records must belong to a restaurant business';
  end if;
  return new;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array[
    'orders', 'group_orders', 'payments', 'refunds', 'receipts', 'shifts', 'cash_movements',
    'expenses', 'inventory', 'stock_movements', 'stock_counts', 'suppliers', 'purchases',
    'purchase_items', 'supplier_payments', 'menu', 'recipes', 'recipe_ingredients',
    'buffet_tracking', 'settlement_reports', 'settings', 'counters', 'terminals', 'daily_summaries'
  ] loop
    execute format('drop trigger if exists %I on public.%I', t || '_business_guard', t);
    execute format(
      'create trigger %I before insert or update of business_id on public.%I for each row execute function public.guard_business_column()',
      t || '_business_guard', t);
  end loop;
end $$;

create or replace function public.guard_business_code()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.code is distinct from old.code then raise exception 'A business code cannot be changed'; end if;
  if new.business_type is distinct from old.business_type then raise exception 'A business type cannot be changed'; end if;
  new.updated_at := public.now_ms();
  return new;
end;
$$;
drop trigger if exists businesses_guard on public.businesses;
create trigger businesses_guard before update on public.businesses
  for each row execute function public.guard_business_code();

-- Membership must match the role's scope and business type.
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
    if t is null or t is distinct from r.business_type then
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
drop trigger if exists business_memberships_guard on public.business_memberships;
create trigger business_memberships_guard before insert or update on public.business_memberships
  for each row execute function public.guard_membership();

-- Group permissions only in group roles.
create or replace function public.guard_role_permission()
returns trigger language plpgsql set search_path = public as $$
begin
  if (select scope from public.roles where id = new.role_id) = 'business'
     and (select scope from public.permissions where code = new.permission_code) = 'group' then
    raise exception 'A business role cannot hold a group permission';
  end if;
  return new;
end;
$$;
drop trigger if exists role_permissions_guard on public.role_permissions;
create trigger role_permissions_guard before insert or update on public.role_permissions
  for each row execute function public.guard_role_permission();

-- =====================================================================
-- 6. Restaurant backfill of memberships (existing active staff only)
-- =====================================================================
-- Existing owners keep owner powers IN THE RESTAURANT. Group-wide ownership is NOT
-- granted here; the confirmed group owner receives it deliberately
-- (scripts/db/grant-group-owner.sql). Existing cashiers keep restaurant access only.
-- Inactive profiles (deactivated or self-registered) receive nothing.

insert into public.business_memberships (user_id, business_id, role_id, granted_by_name)
select p.id, public.restaurant_business_id(), r.id, 'Phase 2 migration'
from public.profiles p
join public.roles r on r.code = case when p.role = 'owner' then 'restaurant_owner' else 'restaurant_cashier' end
where p.active
  and not exists (select 1 from public.business_memberships m where m.user_id = p.id and m.active
                  and m.business_id = public.restaurant_business_id())
on conflict do nothing;

-- =====================================================================
-- 7. Legacy profile columns follow memberships
-- =====================================================================
-- profiles.role is kept for the existing restaurant functions (discount limit, receipts):
-- 'owner' exactly when the person holds restaurant.admin, otherwise 'cashier'.

create or replace function public.sync_legacy_profile(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_owner boolean;
begin
  select exists (
    select 1 from public.business_memberships m
    join public.roles r on r.id = m.role_id and r.active
    join public.role_permissions rp on rp.role_id = r.id and rp.permission_code = 'restaurant.admin'
    where m.user_id = p_user and m.active
      and (m.business_id is null or m.business_id = public.restaurant_business_id())
  ) into v_owner;
  update public.profiles set role = case when v_owner then 'owner' else 'cashier' end
  where id = p_user and role is distinct from case when v_owner then 'owner' else 'cashier' end;
end;
$$;

-- Clients may only change their own display name; access changes go through functions.
create or replace function public.guard_profile_change()
returns trigger language plpgsql set search_path = public as $$
begin
  if public.is_client_request() then
    if tg_op = 'INSERT' then
      raise exception 'Staff accounts are created by the administration screens';
    end if;
    if new.id is distinct from old.id
       or new.role is distinct from old.role
       or new.email is distinct from old.email
       or new.created_at is distinct from old.created_at then
      raise exception 'Roles are assigned through business memberships';
    end if;
    if (new.active is distinct from old.active or new.inventory_access is distinct from old.inventory_access)
       and not public.can_manage_profile(old.id) then
      raise exception 'Only an authorised manager can change access or account status';
    end if;
    if new.name is distinct from old.name and old.id <> auth.uid() and not public.can_manage_profile(old.id) then
      raise exception 'You can only rename yourself';
    end if;
    if new.active is distinct from old.active and not new.active then
      perform public.assert_not_last_admin(old.id, null);
    end if;
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := public.now_ms();
  end if;
  return new;
end;
$$;

-- Never remove the last person who can manage users (group or a business).
-- p_membership null = the whole account is being deactivated.
create or replace function public.assert_not_last_admin(p_user uuid, p_membership uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  b record;
begin
  -- group level
  if exists (
      select 1 from public.business_memberships m
      join public.role_permissions rp on rp.role_id = m.role_id and rp.permission_code = 'group.users'
      where m.user_id = p_user and m.active and m.business_id is null
        and (p_membership is null or m.id = p_membership))
     and not exists (
      select 1 from public.business_memberships m
      join public.profiles p on p.id = m.user_id and p.active
      join public.role_permissions rp on rp.role_id = m.role_id and rp.permission_code = 'group.users'
      where m.active and m.business_id is null and m.user_id <> p_user) then
    raise exception 'At least one active group administrator must remain';
  end if;
  -- each business this membership (or account) manages
  for b in
    select distinct m.business_id from public.business_memberships m
    join public.role_permissions rp on rp.role_id = m.role_id and rp.permission_code = 'business.users'
    where m.user_id = p_user and m.active and m.business_id is not null
      and (p_membership is null or m.id = p_membership)
  loop
    if not exists (
        select 1 from public.business_memberships m
        join public.profiles p on p.id = m.user_id and p.active
        join public.role_permissions rp on rp.role_id = m.role_id and rp.permission_code = 'business.users'
        where m.active and m.user_id <> p_user and (m.business_id = b.business_id or m.business_id is null)) then
      raise exception 'At least one active manager must remain for each business';
    end if;
  end loop;
end;
$$;

-- =====================================================================
-- 8. Row level security: new tables
-- =====================================================================

alter table public.legal_entities enable row level security;
alter table public.businesses enable row level security;
alter table public.branches enable row level security;
alter table public.permissions enable row level security;
alter table public.roles enable row level security;
alter table public.role_permissions enable row level security;
alter table public.business_memberships enable row level security;
alter table public.group_settings enable row level security;
alter table public.rate_limits enable row level security;

create policy legal_entities_select on public.legal_entities for select to authenticated
  using (public.has_group_permission('group.businesses') or public.has_group_permission('finance.consolidated'));
create policy businesses_select on public.businesses for select to authenticated
  using (public.can_see_business(id));
create policy branches_select on public.branches for select to authenticated
  using (public.can_see_business(business_id));
create policy permissions_select on public.permissions for select to authenticated
  using (exists (select 1 from public.profiles where id = auth.uid() and active));
create policy roles_select on public.roles for select to authenticated
  using (exists (select 1 from public.profiles where id = auth.uid() and active));
create policy role_permissions_select on public.role_permissions for select to authenticated
  using (exists (select 1 from public.profiles where id = auth.uid() and active));
create policy memberships_select on public.business_memberships for select to authenticated
  using (user_id = auth.uid()
         or public.has_group_permission('group.users')
         or (business_id is not null and public.has_permission(business_id, 'business.users')));
create policy group_settings_select on public.group_settings for select to authenticated
  using (exists (select 1 from public.profiles where id = auth.uid() and active));
-- rate_limits: no client policy at all (server routes only).

revoke all on public.legal_entities, public.businesses, public.branches, public.permissions, public.roles,
  public.role_permissions, public.business_memberships, public.group_settings, public.rate_limits
  from anon, authenticated;
grant select on public.legal_entities, public.businesses, public.branches, public.permissions, public.roles,
  public.role_permissions, public.business_memberships, public.group_settings to authenticated;

-- =====================================================================
-- 9. Row level security: restaurant tables check the row's business
-- =====================================================================

drop policy if exists audit_select on public.audit_logs;
create policy audit_select on public.audit_logs for select to authenticated
  using (public.has_group_permission('group.audit')
         or (business_id is not null and public.has_permission(business_id, 'business.audit'))
         or (business_id is null and actor_id = auth.uid()));

drop policy if exists buffet_all on public.buffet_tracking;
create policy buffet_all on public.buffet_tracking for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists cash_select on public.cash_movements;
create policy cash_select on public.cash_movements for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin')
         or (public.has_permission(business_id, 'restaurant.sell')
             and exists (select 1 from public.shifts s where s.id = cash_movements.shift_id and s.cashier_id = auth.uid())));

drop policy if exists counters_select on public.counters;
create policy counters_select on public.counters for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists summary_select on public.daily_summaries;
create policy summary_select on public.daily_summaries for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists expenses_select on public.expenses;
create policy expenses_select on public.expenses for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists group_select on public.group_orders;
create policy group_select on public.group_orders for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell'));

drop policy if exists inv_select on public.inventory;
create policy inv_select on public.inventory for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell')
         or public.has_permission(business_id, 'restaurant.inventory'));
drop policy if exists inv_update on public.inventory;
create policy inv_update on public.inventory for update to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists menu_select on public.menu;
create policy menu_select on public.menu for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell')
         or public.has_permission(business_id, 'restaurant.kitchen'));
drop policy if exists menu_write on public.menu;
create policy menu_write on public.menu for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists orders_select on public.orders;
create policy orders_select on public.orders for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell'));
drop policy if exists orders_update on public.orders;
create policy orders_update on public.orders for update to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists pay_select on public.payments;
create policy pay_select on public.payments for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell'));

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select to authenticated
  using (id = auth.uid() or public.has_group_permission('group.users') or public.can_manage_profile(id));
drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles for update to authenticated
  using (id = auth.uid() or public.can_manage_profile(id))
  with check (id = auth.uid() or public.can_manage_profile(id));
drop policy if exists profiles_insert on public.profiles;

drop policy if exists purch_items_select on public.purchase_items;
create policy purch_items_select on public.purchase_items for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));
drop policy if exists purch_select on public.purchases;
create policy purch_select on public.purchases for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists receipts_table_select on public.receipts;
create policy receipts_table_select on public.receipts for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell'));

drop policy if exists recipe_ing_owner on public.recipe_ingredients;
create policy recipe_ing_owner on public.recipe_ingredients for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));
drop policy if exists recipe_owner on public.recipes;
create policy recipe_owner on public.recipes for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists refund_select on public.refunds;
create policy refund_select on public.refunds for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell'));

drop policy if exists settings_select on public.settings;
create policy settings_select on public.settings for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell')
         or public.has_permission(business_id, 'restaurant.kitchen'));
drop policy if exists settings_write on public.settings;
create policy settings_write on public.settings for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists settlement_select on public.settlement_reports;
create policy settlement_select on public.settlement_reports for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists shifts_select on public.shifts;
create policy shifts_select on public.shifts for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin')
         or (cashier_id = auth.uid() and public.has_permission(business_id, 'restaurant.sell')));

drop policy if exists counts_select on public.stock_counts;
create policy counts_select on public.stock_counts for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin')
         or public.has_permission(business_id, 'restaurant.inventory')
         or (public.has_permission(business_id, 'restaurant.sell') and public.has_inventory_access()));

drop policy if exists moves_select on public.stock_movements;
create policy moves_select on public.stock_movements for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell')
         or public.has_permission(business_id, 'restaurant.inventory'));

drop policy if exists supplier_payments_select on public.supplier_payments;
create policy supplier_payments_select on public.supplier_payments for select to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists supp_owner on public.suppliers;
create policy supp_owner on public.suppliers for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));

drop policy if exists term_write on public.terminals;
create policy term_write on public.terminals for all to authenticated
  using (public.has_permission(business_id, 'restaurant.admin'))
  with check (public.has_permission(business_id, 'restaurant.admin'));
drop policy if exists term_select on public.terminals;
create policy term_select on public.terminals for select to authenticated
  using (public.has_permission(business_id, 'restaurant.sell'));

-- Client audit entries: identity from the session, business only where the person has access.
create or replace function public.stamp_audit_identity()
returns trigger language plpgsql set search_path = public as $$
declare
  p public.profiles%rowtype;
begin
  if public.is_client_request() then
    select * into p from public.profiles where id = auth.uid() and active = true;
    if p.id is null then
      raise exception 'Staff profile required';
    end if;
    new.actor_id := p.id;
    new.actor_name := p.name;
    new.actor_role := p.role;
    new.created_at := public.now_ms();
    new.source := 'client';
    -- Restaurant screens log restaurant actions; sign-in and sign-out are group-level.
    if new.business_id is null and new.action not in ('LOGIN', 'LOGOUT')
       and public.can_access_business(public.restaurant_business_id()) then
      new.business_id := public.restaurant_business_id();
    end if;
    if new.business_id is not null and not public.can_access_business(new.business_id) then
      new.business_id := null;
    end if;
  end if;
  return new;
end;
$$;

-- Restaurant functions log against the restaurant.
create or replace function public.write_audit(p_action text, p_message text, p_actor public.profiles, p_meta jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.audit_logs (action, message, actor_id, actor_name, actor_role, created_at, meta, business_id)
  values (p_action, p_message, p_actor.id, p_actor.name, p_actor.role, public.now_ms(), coalesce(p_meta, '{}'::jsonb),
          public.restaurant_business_id());
$$;

create or replace function public.write_group_audit(p_action text, p_message text, p_business uuid, p_meta jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.profiles%rowtype;
begin
  select * into p from public.profiles where id = auth.uid();
  insert into public.audit_logs (action, message, actor_id, actor_name, actor_role, created_at, meta, business_id, source)
  values (p_action, p_message, p.id, coalesce(p.name, 'system'), coalesce(p.role, 'system'), public.now_ms(),
          coalesce(p_meta, '{}'::jsonb), p_business, 'admin');
end;
$$;

-- Storage: receipts only for restaurant sellers (unchanged meaning, membership-based now).
drop policy if exists receipts_read on storage.objects;
create policy receipts_read on storage.objects for select to authenticated
  using (bucket_id = 'receipts' and public.is_staff());

-- =====================================================================
-- 10. What the signed-in person may see and do
-- =====================================================================

create or replace function public.my_access()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_prof public.profiles%rowtype;
  v_group text[];
  v_businesses jsonb;
  v_mfa_needed boolean;
begin
  select * into v_prof from public.profiles where id = auth.uid();
  if v_prof.id is null then
    return jsonb_build_object('active', false, 'group_permissions', '[]'::jsonb, 'businesses', '[]'::jsonb);
  end if;

  select coalesce(array_agg(code order by code), '{}') into v_group
  from public.permissions where scope = 'group' and public.has_group_permission(code);

  select coalesce(jsonb_agg(x order by sort_order, name), '[]'::jsonb) into v_businesses
  from (
    select b.id, b.code, b.name, b.business_type, b.active, b.sort_order,
           (select coalesce(jsonb_agg(p.code order by p.code), '[]'::jsonb)
              from public.permissions p
             where p.scope = 'business' and public.has_permission(b.id, p.code)) as permissions,
           (select coalesce(jsonb_agg(distinct r.name), '[]'::jsonb)
              from public.business_memberships m join public.roles r on r.id = m.role_id
             where m.user_id = v_prof.id and m.active and m.business_id = b.id) as roles
    from public.businesses b
    where public.can_see_business(b.id)
  ) x;

  -- Sensitive memberships exist but the second factor is missing.
  select exists (
    select 1 from public.business_memberships m
    join public.role_permissions rp on rp.role_id = m.role_id
    join public.permissions p on p.code = rp.permission_code and p.sensitive
    where m.user_id = v_prof.id and m.active) and not public.admin_mfa_ok()
  into v_mfa_needed;

  return jsonb_build_object(
    'user_id', v_prof.id,
    'name', v_prof.name,
    'email', v_prof.email,
    'active', v_prof.active,
    'group_permissions', to_jsonb(v_group),
    'group_roles', (select coalesce(jsonb_agg(distinct r.name), '[]'::jsonb)
                      from public.business_memberships m join public.roles r on r.id = m.role_id
                     where m.user_id = v_prof.id and m.active and m.business_id is null),
    'businesses', case when v_prof.active then v_businesses else '[]'::jsonb end,
    'mfa_needed_for_admin', coalesce(v_mfa_needed, false)
  );
end;
$$;

-- Does the caller hold every permission of a role (so they cannot grant more than they have)?
create or replace function public.caller_holds_role(p_role uuid, p_business uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from public.role_permissions rp join public.permissions p on p.code = rp.permission_code
    where rp.role_id = p_role
      and not public.has_permission(case when p.scope = 'group' then null else p_business end, rp.permission_code));
$$;

create or replace function public.can_grant_role(p_role uuid, p_business uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case (select scope from public.roles where id = p_role)
    when 'group' then p_business is null and public.has_group_permission('group.users')
                      and public.caller_holds_role(p_role, null)
    when 'business' then p_business is not null
                      and (public.has_group_permission('group.users') or public.has_permission(p_business, 'business.users'))
                      and public.caller_holds_role(p_role, p_business)
    else false end;
$$;

-- =====================================================================
-- 11. Administration functions (each checks the caller itself)
-- =====================================================================

create or replace function public.admin_profile()
returns public.profiles language plpgsql stable security definer set search_path = public as $$
declare
  v public.profiles%rowtype;
begin
  select * into v from public.profiles where id = auth.uid() and active;
  if v.id is null then raise exception 'Active account required'; end if;
  return v;
end;
$$;

create or replace function public.assign_membership(p_user uuid, p_business uuid, p_role_code text, p_branch uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_role public.roles%rowtype;
  v_id uuid;
  v_target text;
begin
  if p_user = v_actor.id then raise exception 'You cannot change your own access'; end if;
  select * into v_role from public.roles where code = p_role_code and active;
  if v_role.id is null then raise exception 'Unknown role'; end if;
  if not public.can_grant_role(v_role.id, p_business) then raise exception 'Not allowed to grant this role'; end if;
  select name into v_target from public.profiles where id = p_user;
  if v_target is null then raise exception 'Unknown employee'; end if;

  select id into v_id from public.business_memberships
  where user_id = p_user and role_id = v_role.id and active
    and business_id is not distinct from p_business;
  if v_id is not null then return v_id; end if;

  insert into public.business_memberships (user_id, business_id, branch_id, role_id, granted_by, granted_by_name)
  values (p_user, p_business, p_branch, v_role.id, v_actor.id, v_actor.name)
  returning id into v_id;
  perform public.sync_legacy_profile(p_user);
  perform public.write_group_audit('MEMBERSHIP_GRANTED',
    v_actor.name || ' granted ' || v_role.name || ' to ' || v_target, p_business,
    jsonb_build_object('user_id', p_user, 'role', v_role.code, 'membership_id', v_id));
  return v_id;
end;
$$;

create or replace function public.revoke_membership(p_membership uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  m public.business_memberships%rowtype;
  v_role public.roles%rowtype;
begin
  select * into m from public.business_memberships where id = p_membership for update;
  if m.id is null or not m.active then raise exception 'Membership not found'; end if;
  if m.user_id = v_actor.id then raise exception 'You cannot change your own access'; end if;
  select * into v_role from public.roles where id = m.role_id;
  if not public.can_grant_role(m.role_id, m.business_id) then raise exception 'Not allowed to revoke this role'; end if;
  perform public.assert_not_last_admin(m.user_id, m.id);
  update public.business_memberships
     set active = false, revoked_by = v_actor.id, revoked_at = public.now_ms(),
         revoke_reason = left(coalesce(p_reason, ''), 300)
   where id = m.id;
  perform public.sync_legacy_profile(m.user_id);
  perform public.write_group_audit('MEMBERSHIP_REVOKED',
    v_actor.name || ' revoked ' || v_role.name || ' from ' || (select name from public.profiles where id = m.user_id),
    m.business_id, jsonb_build_object('user_id', m.user_id, 'role', v_role.code, 'membership_id', m.id));
end;
$$;

create or replace function public.set_employee_active(p_user uuid, p_active boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_name text;
begin
  if p_user = v_actor.id then raise exception 'You cannot change your own access'; end if;
  if not public.can_manage_profile(p_user) then raise exception 'Not allowed to manage this employee'; end if;
  select name into v_name from public.profiles where id = p_user for update;
  if v_name is null then raise exception 'Unknown employee'; end if;
  if not p_active then perform public.assert_not_last_admin(p_user, null); end if;
  update public.profiles set active = p_active where id = p_user;
  perform public.write_group_audit(case when p_active then 'EMPLOYEE_ACTIVATED' else 'EMPLOYEE_DEACTIVATED' end,
    v_actor.name || case when p_active then ' activated ' else ' deactivated ' end || v_name, null,
    jsonb_build_object('user_id', p_user));
end;
$$;

create or replace function public.update_employee(p_user uuid, p_name text, p_inventory_access boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
begin
  if not public.can_manage_profile(p_user) then raise exception 'Not allowed to manage this employee'; end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 120 then raise exception 'Enter a name'; end if;
  update public.profiles set name = trim(p_name), inventory_access = coalesce(p_inventory_access, inventory_access)
  where id = p_user;
  perform public.write_group_audit('EMPLOYEE_UPDATED', v_actor.name || ' updated ' || trim(p_name), null,
    jsonb_build_object('user_id', p_user));
end;
$$;

create or replace function public.admin_save_business(
  p_id uuid, p_code text, p_name text, p_description text, p_business_type text,
  p_legal_entity_id uuid, p_contact_phone text, p_contact_email text, p_address text,
  p_operating_hours jsonb, p_active boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_group boolean := public.has_group_permission('group.businesses');
  b public.businesses%rowtype;
  v_id uuid;
begin
  if length(trim(coalesce(p_name, ''))) not between 1 and 200 then raise exception 'Enter a business name'; end if;
  if length(coalesce(p_description, '')) > 1000 or length(coalesce(p_address, '')) > 500
     or length(coalesce(p_contact_phone, '')) > 40 or length(coalesce(p_contact_email, '')) > 254 then
    raise exception 'A field is too long';
  end if;
  if p_operating_hours is not null and jsonb_typeof(p_operating_hours) <> 'object' then
    raise exception 'Invalid operating hours';
  end if;

  if p_id is null then
    if not v_group then raise exception 'Group administration access required'; end if;
    insert into public.businesses (code, name, description, business_type, legal_entity_id, contact_phone,
                                   contact_email, address, operating_hours, active, sort_order)
    values (upper(trim(p_code)), trim(p_name), coalesce(p_description, ''), p_business_type, p_legal_entity_id,
            nullif(trim(p_contact_phone), ''), nullif(trim(p_contact_email), ''), nullif(trim(p_address), ''),
            coalesce(p_operating_hours, '{}'::jsonb), coalesce(p_active, true),
            (select coalesce(max(sort_order), 0) + 10 from public.businesses))
    returning id into v_id;
    perform public.write_group_audit('BUSINESS_CREATED', v_actor.name || ' created business ' || upper(trim(p_code)), v_id);
    return v_id;
  end if;

  select * into b from public.businesses where id = p_id for update;
  if b.id is null then raise exception 'Business not found'; end if;
  if not (v_group or public.has_permission(p_id, 'business.settings')) then
    raise exception 'Not allowed to edit this business';
  end if;
  if not v_group and (p_active is distinct from b.active or p_legal_entity_id is distinct from b.legal_entity_id) then
    raise exception 'Only group administration can change status or legal entity';
  end if;
  update public.businesses set
    name = trim(p_name), description = coalesce(p_description, ''),
    legal_entity_id = p_legal_entity_id,
    contact_phone = nullif(trim(p_contact_phone), ''), contact_email = nullif(trim(p_contact_email), ''),
    address = nullif(trim(p_address), ''), operating_hours = coalesce(p_operating_hours, operating_hours),
    active = coalesce(p_active, active)
  where id = p_id;
  perform public.write_group_audit('BUSINESS_UPDATED', v_actor.name || ' updated business ' || b.code, p_id);
  return p_id;
end;
$$;

create or replace function public.admin_save_branch(
  p_id uuid, p_business uuid, p_code text, p_name text, p_address text, p_phone text,
  p_operating_hours jsonb, p_active boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_id uuid;
  v_business uuid := p_business;
begin
  if p_id is not null then
    select business_id into v_business from public.branches where id = p_id;
    if v_business is null then raise exception 'Branch not found'; end if;
  end if;
  if not (public.has_group_permission('group.businesses') or public.has_permission(v_business, 'business.settings')) then
    raise exception 'Not allowed to manage branches of this business';
  end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 200 then raise exception 'Enter a branch name'; end if;
  if p_id is null then
    insert into public.branches (business_id, code, name, address, phone, operating_hours, active)
    values (v_business, upper(trim(p_code)), trim(p_name), nullif(trim(p_address), ''), nullif(trim(p_phone), ''),
            coalesce(p_operating_hours, '{}'::jsonb), coalesce(p_active, true))
    returning id into v_id;
  else
    update public.branches set name = trim(p_name), address = nullif(trim(p_address), ''),
      phone = nullif(trim(p_phone), ''), operating_hours = coalesce(p_operating_hours, operating_hours),
      active = coalesce(p_active, active), updated_at = public.now_ms()
    where id = p_id returning id into v_id;
  end if;
  perform public.write_group_audit('BRANCH_SAVED', v_actor.name || ' saved branch ' || trim(p_name), v_business);
  return v_id;
end;
$$;

create or replace function public.admin_save_legal_entity(
  p_id uuid, p_name text, p_legal_name_en text, p_legal_name_ar text, p_commercial_registration text,
  p_vat_registered boolean, p_vat_number text, p_country text, p_address text, p_notes text, p_active boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_id uuid;
begin
  if not public.has_group_permission('group.businesses') then raise exception 'Group administration access required'; end if;
  if coalesce(p_vat_registered, false) and nullif(trim(p_vat_number), '') is null then
    raise exception 'Enter the VAT number from the registration certificate';
  end if;
  if p_id is null then
    insert into public.legal_entities (name, legal_name_en, legal_name_ar, commercial_registration, vat_registered,
                                       vat_number, country, address, notes, active)
    values (trim(p_name), nullif(trim(p_legal_name_en), ''), nullif(trim(p_legal_name_ar), ''),
            nullif(trim(p_commercial_registration), ''), coalesce(p_vat_registered, false), nullif(trim(p_vat_number), ''),
            coalesce(nullif(trim(p_country), ''), 'SA'), nullif(trim(p_address), ''), nullif(trim(p_notes), ''),
            coalesce(p_active, true))
    returning id into v_id;
  else
    update public.legal_entities set name = trim(p_name), legal_name_en = nullif(trim(p_legal_name_en), ''),
      legal_name_ar = nullif(trim(p_legal_name_ar), ''), commercial_registration = nullif(trim(p_commercial_registration), ''),
      vat_registered = coalesce(p_vat_registered, false), vat_number = nullif(trim(p_vat_number), ''),
      country = coalesce(nullif(trim(p_country), ''), 'SA'), address = nullif(trim(p_address), ''),
      notes = nullif(trim(p_notes), ''), active = coalesce(p_active, active), updated_at = public.now_ms()
    where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Legal entity not found'; end if;
  end if;
  perform public.write_group_audit('LEGAL_ENTITY_SAVED', v_actor.name || ' saved legal entity ' || trim(p_name), null);
  return v_id;
end;
$$;

create or replace function public.admin_create_role(p_code text, p_name text, p_scope text, p_business_type text, p_description text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_id uuid;
begin
  if not public.has_group_permission('group.roles') then raise exception 'Role administration access required'; end if;
  insert into public.roles (code, name, scope, business_type, description, is_system)
  values (lower(trim(p_code)), trim(p_name), p_scope, case when p_scope = 'group' then null else p_business_type end,
          coalesce(p_description, ''), false)
  returning id into v_id;
  perform public.write_group_audit('ROLE_CREATED', v_actor.name || ' created role ' || trim(p_name), null);
  return v_id;
end;
$$;

create or replace function public.admin_set_role_permissions(p_role_code text, p_permissions text[])
returns void language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
  v_role public.roles%rowtype;
  v_code text;
begin
  if not public.has_group_permission('group.roles') then raise exception 'Role administration access required'; end if;
  select * into v_role from public.roles where code = p_role_code for update;
  if v_role.id is null then raise exception 'Unknown role'; end if;
  if v_role.code in ('super_admin', 'group_owner') then raise exception 'The full-access roles cannot be edited'; end if;
  foreach v_code in array coalesce(p_permissions, '{}') loop
    if not exists (select 1 from public.permissions where code = v_code) then raise exception 'Unknown permission %', v_code; end if;
    -- the caller must hold a permission at group level to hand it out (group owners hold all)
    if not exists (select 1 from public.business_memberships m
                   join public.role_permissions rp on rp.role_id = m.role_id and rp.permission_code = v_code
                   where m.user_id = v_actor.id and m.active and m.business_id is null) then
      raise exception 'You cannot grant a permission you do not hold: %', v_code;
    end if;
  end loop;
  delete from public.role_permissions where role_id = v_role.id and permission_code <> all (coalesce(p_permissions, '{}'));
  insert into public.role_permissions (role_id, permission_code)
  select v_role.id, unnest(coalesce(p_permissions, '{}')) on conflict do nothing;
  -- legacy restaurant role column follows the new permission set
  perform public.sync_legacy_profile(m.user_id) from public.business_memberships m where m.role_id = v_role.id and m.active;
  perform public.write_group_audit('ROLE_PERMISSIONS_CHANGED', v_actor.name || ' changed permissions of ' || v_role.name, null,
    jsonb_build_object('role', v_role.code, 'permissions', to_jsonb(p_permissions)));
end;
$$;

create or replace function public.admin_set_group_settings(p_group_name text, p_require_admin_mfa boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_actor public.profiles%rowtype := public.admin_profile();
begin
  if not public.has_group_permission('group.security') then raise exception 'Security administration access required'; end if;
  if coalesce(p_require_admin_mfa, false) and public.current_aal() <> 'aal2' then
    raise exception 'Sign in with your authenticator code before requiring it';
  end if;
  update public.group_settings set group_name = coalesce(nullif(trim(p_group_name), ''), group_name),
    require_admin_mfa = coalesce(p_require_admin_mfa, require_admin_mfa), updated_at = public.now_ms()
  where id = 'group';
  perform public.write_group_audit('GROUP_SETTINGS_CHANGED', v_actor.name || ' changed group settings', null,
    jsonb_build_object('require_admin_mfa', p_require_admin_mfa));
end;
$$;

-- Server-route helper: may the caller create an employee for this business?
create or replace function public.can_provision_employee(p_business uuid, p_role_code text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active)
     and public.can_grant_role((select id from public.roles where code = p_role_code and active), p_business);
$$;

-- =====================================================================
-- 12. Trusted setup functions (service role / SQL editor only, never clients)
-- =====================================================================

create or replace function public.service_grant_membership(p_user uuid, p_business_code text, p_role_code text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_business uuid := (select id from public.businesses where code = p_business_code);
  v_role uuid := (select id from public.roles where code = p_role_code);
begin
  if v_role is null then raise exception 'Unknown role %', p_role_code; end if;
  select id into v_id from public.business_memberships
  where user_id = p_user and role_id = v_role and active and business_id is not distinct from v_business;
  if v_id is null then
    insert into public.business_memberships (user_id, business_id, role_id, granted_by_name)
    values (p_user, v_business, v_role, 'system setup') returning id into v_id;
  end if;
  perform public.sync_legacy_profile(p_user);
  return v_id;
end;
$$;

-- Give a person exactly one restaurant role (used by setup scripts and tests).
create or replace function public.service_set_restaurant_role(p_user uuid, p_role_code text)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.business_memberships m set active = false, revoked_at = public.now_ms(), revoke_reason = 'system setup'
  where m.user_id = p_user and m.active and m.business_id = public.restaurant_business_id()
    and m.role_id <> (select id from public.roles where code = p_role_code);
  if p_role_code is not null then
    perform public.service_grant_membership(p_user, 'KY-RESTAURANT', p_role_code);
  end if;
  perform public.sync_legacy_profile(p_user);
end;
$$;

-- Deliberate grant of group-wide ownership to the confirmed group owner.
create or replace function public.bootstrap_group_owner(p_email text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := (select id from public.profiles where lower(email) = lower(trim(p_email)) and active);
begin
  if v_user is null then raise exception 'No active account with that email'; end if;
  return public.service_grant_membership(v_user, null, 'group_owner');
end;
$$;

-- Shared rate limiter for the server routes.
create or replace function public.hit_rate_limit(p_key text, p_limit integer, p_window_ms bigint)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := public.now_ms();
  v_hits integer;
begin
  insert into public.rate_limits as r (key, window_start, hits) values (left(p_key, 200), v_now, 1)
  on conflict (key) do update set
    hits = case when r.window_start + p_window_ms < v_now then 1 else r.hits + 1 end,
    window_start = case when r.window_start + p_window_ms < v_now then v_now else r.window_start end
  returning hits into v_hits;
  delete from public.rate_limits where window_start < v_now - 86400000;
  return v_hits <= p_limit;
end;
$$;

-- =====================================================================
-- 13. Finance workspace foundation (reports only; the ledger is Phase 3)
-- =====================================================================

create or replace function public.financial_report_internal(p_business uuid, p_from text, p_to text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_sales jsonb;
  v_group jsonb;
  v_refunds jsonb;
  v_received jsonb;
  v_paid_out jsonb;
  v_expenses jsonb;
  v_purchases jsonb;
  v_outstanding jsonb;
  v_pos_ex integer;
  v_group_ex integer;
  v_refund_ex integer;
  v_reversed_ex integer;
  v_exp integer;
begin
  if p_from !~ '^\d{4}-\d{2}-\d{2}$' or p_to !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;

  select jsonb_build_object(
    'orders', count(*),
    'gross_halalas', coalesce(sum(subtotal_halalas), 0),
    'discounts_halalas', coalesce(sum(discount_halalas), 0),
    'net_inc_vat_halalas', coalesce(sum(total_halalas), 0),
    'vat_halalas', coalesce(sum(vat_amount_halalas), 0),
    'net_ex_vat_halalas', coalesce(sum(total_halalas - vat_amount_halalas), 0))
  into v_sales
  from public.orders where business_id = p_business and date_key between p_from and p_to;
  v_pos_ex := (v_sales->>'net_ex_vat_halalas')::integer;

  select jsonb_build_object(
    'completed_orders', count(*) filter (where revenue_date between p_from and p_to),
    'revenue_inc_vat_halalas', coalesce(sum(total_halalas) filter (where revenue_date between p_from and p_to), 0),
    'vat_halalas', coalesce(sum(vat_amount_halalas) filter (where revenue_date between p_from and p_to), 0),
    'reversed_halalas', coalesce(sum(total_halalas) filter (
        where revenue_reversed_at is not null and public.business_date_key(revenue_reversed_at) between p_from and p_to), 0),
    'reversed_vat_halalas', coalesce(sum(vat_amount_halalas) filter (
        where revenue_reversed_at is not null and public.business_date_key(revenue_reversed_at) between p_from and p_to), 0))
  into v_group
  from public.group_orders where business_id = p_business;
  v_group_ex := (v_group->>'revenue_inc_vat_halalas')::integer - (v_group->>'vat_halalas')::integer;
  v_reversed_ex := (v_group->>'reversed_halalas')::integer - (v_group->>'reversed_vat_halalas')::integer;

  select jsonb_build_object(
    'approved_count', count(*) filter (where status = 'approved' and revenue_reversal),
    'approved_halalas', coalesce(sum(amount_halalas) filter (where status = 'approved' and revenue_reversal), 0),
    'vat_halalas', coalesce(sum(vat_amount_halalas) filter (where status = 'approved' and revenue_reversal), 0),
    'ex_vat_halalas', coalesce(sum(ex_vat_halalas) filter (where status = 'approved' and revenue_reversal), 0),
    'deposit_returns_halalas', coalesce(sum(amount_halalas) filter (where status = 'approved' and not revenue_reversal), 0),
    'awaiting_settlement_halalas', coalesce(sum(amount_halalas) filter (
        where status = 'approved' and settlement_status in ('awaiting_payout', 'pending_confirmation')), 0))
  into v_refunds
  from public.refunds where business_id = p_business and business_date between p_from and p_to;
  v_refunds := v_refunds || jsonb_build_object(
    'pending_count', (select count(*) from public.refunds where business_id = p_business and status = 'pending'),
    'pending_halalas', (select coalesce(sum(amount_halalas), 0) from public.refunds where business_id = p_business and status = 'pending'));
  v_refund_ex := (v_refunds->>'ex_vat_halalas')::integer;

  select coalesce(jsonb_object_agg(pm, amt), '{}'::jsonb) into v_received
  from (select payment_method pm, sum(amount_halalas) amt from public.payments
        where business_id = p_business and direction = 'in' and status = 'completed' and business_date between p_from and p_to group by 1) s;
  select coalesce(jsonb_object_agg(pm, amt), '{}'::jsonb) into v_paid_out
  from (select payment_method pm, sum(amount_halalas) amt from public.payments
        where business_id = p_business and direction = 'out' and status = 'completed' and business_date between p_from and p_to group by 1) s;

  select coalesce(sum(amount_halalas), 0) into v_exp from public.expenses where business_id = p_business and date_key between p_from and p_to;
  select jsonb_build_object('total_halalas', v_exp,
           'by_category', coalesce((select jsonb_object_agg(category, amt) from (
              select category, sum(amount_halalas) amt from public.expenses
              where business_id = p_business and date_key between p_from and p_to group by 1) c), '{}'::jsonb))
  into v_expenses;

  select jsonb_build_object('count', count(*), 'total_halalas', coalesce(sum(total_halalas), 0),
           'vat_halalas', coalesce(sum(vat_halalas), 0), 'paid_halalas', coalesce(sum(paid_halalas), 0))
  into v_purchases
  from public.purchases where business_id = p_business and date_key between p_from and p_to;

  select jsonb_build_object(
    'group_balance_due_halalas', coalesce(sum(balance_halalas) filter (where status <> 'cancelled'), 0),
    'customer_deposits_held_halalas', coalesce(sum(paid_halalas - refunded_halalas) filter (
        where status = 'pending' and revenue_recognized_at is null), 0),
    'cancelled_credit_halalas', coalesce(sum(paid_halalas - refunded_halalas) filter (where status = 'cancelled'), 0),
    'supplier_balance_halalas', (select coalesce(sum(total_halalas - paid_halalas), 0) from public.purchases where business_id = p_business))
  into v_outstanding
  from public.group_orders where business_id = p_business;

  return jsonb_build_object(
    'business_id', p_business, 'from', p_from, 'to', p_to,
    'pos_sales', v_sales,
    'group_orders', v_group,
    'refunds', v_refunds,
    'payments_received', v_received,
    'refunds_paid_out', v_paid_out,
    'cash_received_halalas', coalesce((v_received->>'cash')::integer, 0),
    'electronic_received_halalas', (select coalesce(sum(value::integer), 0) from jsonb_each_text(v_received) where key <> 'cash'),
    'expenses', v_expenses,
    'purchases', v_purchases,
    'outstanding', v_outstanding,
    'net_sales_ex_vat_halalas', v_pos_ex + v_group_ex - v_refund_ex - v_reversed_ex,
    'preliminary_operational_estimate_halalas', v_pos_ex + v_group_ex - v_refund_ex - v_reversed_ex - v_exp,
    'estimate_note', 'Preliminary operational estimate: net sales excluding VAT minus recorded expenses. Not verified net profit (no cost of goods, payroll accruals or ledger yet).'
  );
end;
$$;

-- Same result as Phase 1B for the restaurant owner; now limited to the restaurant's rows.
create or replace function public.restaurant_financial_report(p_from text, p_to text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.is_owner() or public.has_permission(public.restaurant_business_id(), 'finance.reports')) then
    raise exception 'Owner access required';
  end if;
  return public.financial_report_internal(public.restaurant_business_id(), p_from, p_to);
end;
$$;

create or replace function public.business_has_operations(p_business uuid)
returns boolean language sql stable security definer set search_path = public as $$
  -- Only restaurant operations exist in Phase 2. Catering (Phase 5) and laundry (Phase 6) record nothing yet.
  select (select business_type from public.businesses where id = p_business) = 'restaurant';
$$;

create or replace function public.finance_business_report(p_business uuid, p_from text, p_to text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission(p_business, 'finance.reports') then raise exception 'Financial access required'; end if;
  if not public.business_has_operations(p_business) then
    return jsonb_build_object('business_id', p_business, 'from', p_from, 'to', p_to, 'status', 'no_operations');
  end if;
  return public.financial_report_internal(p_business, p_from, p_to) || jsonb_build_object('status', 'available');
end;
$$;

-- Restricted read-only figures (investors): totals only, no transactions, customers or staff.
create or replace function public.finance_summary_internal(p_business uuid, p_from text, p_to text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  r jsonb;
begin
  if not public.business_has_operations(p_business) then
    return jsonb_build_object('business_id', p_business, 'status', 'no_operations');
  end if;
  r := public.financial_report_internal(p_business, p_from, p_to);
  return jsonb_build_object(
    'business_id', p_business,
    'status', 'available',
    'net_sales_ex_vat_halalas', r->'net_sales_ex_vat_halalas',
    'vat_halalas', ((r->'pos_sales'->>'vat_halalas')::integer + (r->'group_orders'->>'vat_halalas')::integer
                    - (r->'refunds'->>'vat_halalas')::integer - (r->'group_orders'->>'reversed_vat_halalas')::integer),
    'refunds_halalas', r->'refunds'->'approved_halalas',
    'expenses_halalas', r->'expenses'->'total_halalas',
    'preliminary_operational_estimate_halalas', r->'preliminary_operational_estimate_halalas',
    'estimate_note', r->'estimate_note');
end;
$$;

create or replace function public.finance_summary(p_business uuid, p_from text, p_to text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if p_from !~ '^\d{4}-\d{2}-\d{2}$' or p_to !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;
  if not (public.has_permission(p_business, 'finance.summary') or public.has_permission(p_business, 'finance.reports')) then
    raise exception 'Financial access required';
  end if;
  return public.finance_summary_internal(p_business, p_from, p_to);
end;
$$;

create or replace function public.finance_consolidated(p_from text, p_to text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_rows jsonb;
begin
  if not public.has_group_permission('finance.consolidated') then raise exception 'Consolidated financial access required'; end if;
  if p_from !~ '^\d{4}-\d{2}-\d{2}$' or p_to !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;
  select coalesce(jsonb_agg(public.finance_summary_internal(b.id, p_from, p_to)
                    || jsonb_build_object('code', b.code, 'name', b.name, 'business_type', b.business_type)
                  order by b.sort_order), '[]'::jsonb)
  into v_rows
  from public.businesses b where b.active;
  return jsonb_build_object(
    'from', p_from, 'to', p_to,
    'businesses', v_rows,
    'total_net_sales_ex_vat_halalas', (select coalesce(sum((x->>'net_sales_ex_vat_halalas')::integer), 0)
                                        from jsonb_array_elements(v_rows) x where x->>'status' = 'available'),
    'total_expenses_halalas', (select coalesce(sum((x->>'expenses_halalas')::integer), 0)
                                 from jsonb_array_elements(v_rows) x where x->>'status' = 'available'),
    'total_preliminary_estimate_halalas', (select coalesce(sum((x->>'preliminary_operational_estimate_halalas')::integer), 0)
                                             from jsonb_array_elements(v_rows) x where x->>'status' = 'available'),
    'estimate_note', 'Preliminary operational estimate, not verified net profit. The group ledger arrives in Phase 3.');
end;
$$;

-- =====================================================================
-- 14. Realtime: access changes reach open screens
-- =====================================================================

do $$
declare
  t text;
begin
  foreach t in array array['business_memberships', 'businesses', 'branches'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime'
                   and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- =====================================================================
-- 16. finalize_sale: require the restaurant membership (was: any active account)
-- =====================================================================
-- Identical to the Phase 1B function except for the added is_staff() check.

CREATE OR REPLACE FUNCTION public.finalize_sale(p_items jsonb, p_payments jsonb, p_discount_halalas integer DEFAULT 0, p_idempotency_key text DEFAULT NULL::text, p_terminal_id text DEFAULT 'POS-01'::text, p_discount_reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  uid uuid := auth.uid();
  prof public.profiles%rowtype;
  st public.settings%rowtype;
  sid uuid;
  item jsonb;
  menu_row public.menu%rowtype;
  qty integer;
  lines jsonb := '[]'::jsonb;
  subtotal integer := 0;
  discount integer := 0;
  net integer;
  split record;
  pay jsonb;
  paid integer := 0;
  method text;
  amt integer;
  order_id uuid;
  order_no text;
  existing uuid;
  p_cash integer := 0;
  p_card integer := 0;
  p_mada integer := 0;
  p_apple integer := 0;
  p_mobile integer := 0;
  nowms bigint := public.now_ms();
  datekey text := public.business_date_key(nowms);
  term text;
begin
  if uid is null then raise exception 'Not signed in'; end if;
  select * into prof from public.profiles where id = uid and active = true;
  if prof.id is null then raise exception 'Staff profile required'; end if;
  -- Phase 2: selling needs the restaurant.sell permission (membership), not only an active account.
  if not public.is_staff() then raise exception 'Staff profile required'; end if;
  select * into st from public.settings where id = 'restaurant';
  sid := public.current_open_shift(uid);
  if st.require_open_shift and prof.role = 'cashier' and sid is null then
    raise exception 'Open a shift before selling';
  end if;

  if p_idempotency_key is not null and length(p_idempotency_key) > 8 then
    select id into existing from public.orders where idempotency_key = p_idempotency_key;
    if existing is not null then
      return (select to_jsonb(o) from public.orders o where o.id = existing);
    end if;
  end if;

  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 then
    raise exception 'Add at least one menu item';
  end if;

  for item in select * from jsonb_array_elements(p_items)
  loop
    qty := greatest(0, coalesce((item->>'quantity')::integer, 0));
    if qty < 1 or qty > 1000 then raise exception 'Invalid quantity'; end if;
    select * into menu_row from public.menu where id = (item->>'menu_id')::uuid and archived = false;
    if menu_row.id is null then raise exception 'Unknown menu item'; end if;
    if menu_row.available is not true or menu_row.sold_out is true then
      raise exception '% is not available', menu_row.name;
    end if;
    subtotal := subtotal + (menu_row.price_halalas * qty);
    lines := lines || jsonb_build_array(jsonb_build_object(
      'menu_id', menu_row.id,
      'name', menu_row.name,
      'quantity', qty,
      'unit_price_halalas', menu_row.price_halalas,
      'total_halalas', menu_row.price_halalas * qty
    ));
  end loop;

  discount := greatest(0, coalesce(p_discount_halalas, 0));
  if discount > subtotal then raise exception 'Discount cannot exceed subtotal'; end if;
  if prof.role <> 'owner' and discount > coalesce(st.cashier_max_discount_halalas, 0) then
    raise exception 'Discount requires owner approval';
  end if;
  net := subtotal - discount;
  select * into split from public.vat_split(net, st.vat_enabled, st.vat_inclusive, st.vat_rate_basis_points);

  if jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) < 1 then
    raise exception 'Add a payment';
  end if;
  for pay in select * from jsonb_array_elements(p_payments)
  loop
    method := coalesce(pay->>'method', '');
    amt := coalesce((pay->>'amount_halalas')::integer, 0);
    if not public.valid_payment_method(method) or method = 'mobile' then
      raise exception 'Unsupported payment method';
    end if;
    if amt < 0 then raise exception 'Invalid payment amount'; end if;
    paid := paid + amt;
    -- Legacy daily-summary buckets: visa -> card, bank transfer / other -> mobile ("other").
    if method = 'cash' then p_cash := p_cash + amt;
    elsif method in ('card', 'visa') then p_card := p_card + amt;
    elsif method = 'mada' then p_mada := p_mada + amt;
    elsif method = 'apple_pay' then p_apple := p_apple + amt;
    else p_mobile := p_mobile + amt;
    end if;
  end loop;
  if paid <> split.total then
    raise exception 'Payments must equal the official total';
  end if;
  if p_cash > 0 and sid is null then
    raise exception 'Open a shift before taking cash';
  end if;

  term := coalesce(nullif(p_terminal_id, ''), st.default_terminal_id, 'POS-01');
  order_no := public.next_order_number('student_orders', coalesce(st.student_order_prefix, 'S'));
  insert into public.orders (
    order_number, type, lines, subtotal_halalas, discount_halalas, total_halalas,
    payment_method, status, cashier_id, cashier_name, created_at, updated_at, date_key,
    shift_id, terminal_id, vat_amount_halalas, vat_rate_basis_points,
    subtotal_ex_vat_halalas, total_inc_vat_halalas, discount_reason,
    zatca_status, issued_at, idempotency_key, invoice_uuid
  ) values (
    order_no, 'student', lines, subtotal, discount, split.total,
    coalesce(p_payments->0->>'method', 'cash'), 'completed', uid, prof.name, nowms, nowms, datekey,
    sid, term,
    split.vat, case when st.vat_enabled then st.vat_rate_basis_points else 0 end,
    split.ex_vat, split.total, coalesce(p_discount_reason, ''),
    'not_required', now(), nullif(p_idempotency_key, ''), gen_random_uuid()
  ) returning id into order_id;

  for pay in select * from jsonb_array_elements(p_payments)
  loop
    if coalesce((pay->>'amount_halalas')::integer, 0) > 0 then
      insert into public.payments (
        order_id, amount_halalas, payment_method, provider, transaction_reference, status, terminal_id,
        cashier_id, created_at, direction, kind, shift_id, business_date, recorded_by_name
      ) values (
        order_id, (pay->>'amount_halalas')::integer, pay->>'method',
        coalesce(pay->>'provider', ''), coalesce(pay->>'transaction_reference', ''),
        'completed', term, uid, nowms, 'in', 'sale', sid, datekey, prof.name
      );
    end if;
  end loop;

  perform public.bump_daily_summary(
    datekey, split.total, split.total, 0, p_cash, p_card, p_mobile, 1, 1, 0, 0, p_mada, p_apple, 0, discount
  );
  insert into public.audit_logs (action, message, actor_id, actor_name, actor_role, created_at, meta)
  values ('ORDER_CREATED', prof.name || ' created ' || order_no, uid, prof.name, prof.role, nowms,
    jsonb_build_object('order_number', order_no, 'total', split.total));

  return (select to_jsonb(o) from public.orders o where o.id = order_id);
end;
$function$;

-- =====================================================================
-- 15. Function privileges: deny by default, explicit allow-list
-- =====================================================================

revoke execute on function public.restaurant_business_id() from public, anon;
revoke execute on function public.restaurant_main_branch_id() from public, anon;
revoke execute on function public.admin_mfa_ok() from public, anon;
revoke execute on function public.has_permission(uuid, text) from public, anon;
revoke execute on function public.has_group_permission(text) from public, anon;
revoke execute on function public.can_access_business(uuid) from public, anon;
revoke execute on function public.can_see_business(uuid) from public, anon;
revoke execute on function public.can_manage_profile(uuid) from public, anon;
revoke execute on function public.is_staff() from public, anon;
revoke execute on function public.is_owner() from public, anon;
revoke execute on function public.has_inventory_access() from public, anon;
revoke execute on function public.my_access() from public, anon;
revoke execute on function public.caller_holds_role(uuid, uuid) from public, anon;
revoke execute on function public.can_grant_role(uuid, uuid) from public, anon;
revoke execute on function public.can_provision_employee(uuid, text) from public, anon;
revoke execute on function public.assign_membership(uuid, uuid, text, uuid) from public, anon;
revoke execute on function public.revoke_membership(uuid, text) from public, anon;
revoke execute on function public.set_employee_active(uuid, boolean) from public, anon;
revoke execute on function public.update_employee(uuid, text, boolean) from public, anon;
revoke execute on function public.admin_save_business(uuid, text, text, text, text, uuid, text, text, text, jsonb, boolean) from public, anon;
revoke execute on function public.admin_save_branch(uuid, uuid, text, text, text, text, jsonb, boolean) from public, anon;
revoke execute on function public.admin_save_legal_entity(uuid, text, text, text, text, boolean, text, text, text, text, boolean) from public, anon;
revoke execute on function public.admin_create_role(text, text, text, text, text) from public, anon;
revoke execute on function public.admin_set_role_permissions(text, text[]) from public, anon;
revoke execute on function public.admin_set_group_settings(text, boolean) from public, anon;
revoke execute on function public.restaurant_financial_report(text, text) from public, anon;
revoke execute on function public.finance_business_report(uuid, text, text) from public, anon;
revoke execute on function public.finance_summary(uuid, text, text) from public, anon;
revoke execute on function public.finance_consolidated(text, text) from public, anon;
revoke execute on function public.business_has_operations(uuid) from public, anon;

-- internal only
revoke execute on function public.admin_profile() from public, anon, authenticated;
revoke execute on function public.sync_legacy_profile(uuid) from public, anon, authenticated;
revoke execute on function public.assert_not_last_admin(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.write_group_audit(text, text, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.write_audit(text, text, public.profiles, jsonb) from public, anon, authenticated;
revoke execute on function public.active_staff() from public, anon, authenticated;
revoke execute on function public.financial_report_internal(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.finance_summary_internal(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.guard_business_column() from public, anon, authenticated;
revoke execute on function public.guard_business_code() from public, anon, authenticated;
revoke execute on function public.guard_membership() from public, anon, authenticated;
revoke execute on function public.guard_role_permission() from public, anon, authenticated;
revoke execute on function public.guard_profile_change() from public, anon, authenticated;
revoke execute on function public.stamp_audit_identity() from public, anon, authenticated;
-- trusted setup: service role and SQL editor only
revoke execute on function public.service_grant_membership(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.service_set_restaurant_role(uuid, text) from public, anon, authenticated;
revoke execute on function public.bootstrap_group_owner(text) from public, anon, authenticated;
revoke execute on function public.hit_rate_limit(text, integer, bigint) from public, anon, authenticated;

grant execute on function public.restaurant_business_id() to authenticated;
grant execute on function public.has_permission(uuid, text) to authenticated;
grant execute on function public.has_group_permission(text) to authenticated;
grant execute on function public.can_access_business(uuid) to authenticated;
grant execute on function public.is_staff() to authenticated;
grant execute on function public.is_owner() to authenticated;
grant execute on function public.has_inventory_access() to authenticated;
grant execute on function public.my_access() to authenticated;
grant execute on function public.can_provision_employee(uuid, text) to authenticated;
grant execute on function public.assign_membership(uuid, uuid, text, uuid) to authenticated;
grant execute on function public.revoke_membership(uuid, text) to authenticated;
grant execute on function public.set_employee_active(uuid, boolean) to authenticated;
grant execute on function public.update_employee(uuid, text, boolean) to authenticated;
grant execute on function public.admin_save_business(uuid, text, text, text, text, uuid, text, text, text, jsonb, boolean) to authenticated;
grant execute on function public.admin_save_branch(uuid, uuid, text, text, text, text, jsonb, boolean) to authenticated;
grant execute on function public.admin_save_legal_entity(uuid, text, text, text, text, boolean, text, text, text, text, boolean) to authenticated;
grant execute on function public.admin_create_role(text, text, text, text, text) to authenticated;
grant execute on function public.admin_set_role_permissions(text, text[]) to authenticated;
grant execute on function public.admin_set_group_settings(text, boolean) to authenticated;
grant execute on function public.restaurant_financial_report(text, text) to authenticated;
grant execute on function public.finance_business_report(uuid, text, text) to authenticated;
grant execute on function public.finance_summary(uuid, text, text) to authenticated;
grant execute on function public.finance_consolidated(text, text) to authenticated;
-- RLS helpers evaluated inside policies run as the querying role
grant execute on function public.can_see_business(uuid) to authenticated;
grant execute on function public.can_manage_profile(uuid) to authenticated;
grant execute on function public.admin_mfa_ok() to authenticated;
grant execute on function public.restaurant_main_branch_id() to authenticated;
grant execute on function public.caller_holds_role(uuid, uuid) to authenticated;
grant execute on function public.can_grant_role(uuid, uuid) to authenticated;
grant execute on function public.business_has_operations(uuid) to authenticated;

grant execute on all functions in schema public to service_role;
