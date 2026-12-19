-- Kak Yah Group ERP — Phase 1A, step 1 of 2: PREPARE (backward compatible).
--
-- Additive and non-destructive: no table, column or row is dropped or changed.
-- Adds helper functions, owner-MFA support, profile and audit guards, safe sign-up
-- defaults, and the new server functions create_group_order and record_expense.
-- The CURRENT production app keeps working after this step, so it can be applied
-- before the new app version is deployed.
--
-- Production: only with the owner's explicit approval, after backup and schema
-- comparison (docs/erp/MIGRATIONS.md). In the SQL Editor wrap in BEGIN; ... COMMIT;

-- =====================================================================
-- 1. Helpers
-- =====================================================================

-- True when the statement comes from an API end user (browser), as opposed to the
-- service role, a SECURITY DEFINER function (runs as its owner) or a database admin.
create or replace function public.is_client_request()
returns boolean
language sql
stable
set search_path = public
as $$
  select current_user in ('authenticated', 'anon');
$$;

-- Authentication assurance level of the current session ('aal1' or 'aal2').
create or replace function public.current_aal()
returns text
language sql
stable
set search_path = public
as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'aal', 'aal1');
$$;

-- Riyadh business date, used by functions added here (full standardisation is Phase 1B).
create or replace function public.business_date_key(p_ms bigint default null)
returns text
language sql
stable
set search_path = public
as $$
  select to_char(
    (case when p_ms is null then now() else to_timestamp(p_ms / 1000.0) end) at time zone 'Asia/Riyadh',
    'YYYY-MM-DD');
$$;

-- =====================================================================
-- 2. Owner MFA support (off by default; no behaviour change until enabled)
-- =====================================================================

alter table public.settings add column if not exists require_owner_mfa boolean not null default false;

create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and active = true and role = 'owner'
  )
  and (
    public.current_aal() = 'aal2'
    or not coalesce((select s.require_owner_mfa from public.settings s where s.id = 'restaurant'), false)
  );
$$;

create or replace function public.guard_settings_update()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_client_request()
     and new.require_owner_mfa is true
     and coalesce(old.require_owner_mfa, false) is false
     and public.current_aal() <> 'aal2' then
    raise exception 'Sign in with your authenticator app before making MFA mandatory';
  end if;
  return new;
end;
$$;

drop trigger if exists settings_guard on public.settings;
create trigger settings_guard before update on public.settings
for each row execute function public.guard_settings_update();

-- =====================================================================
-- 3. Profiles: no self-escalation, no self-created profiles, no owner lock-out
-- =====================================================================

create or replace function public.guard_profile_change()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  remaining integer;
begin
  if public.is_client_request() then
    if tg_op = 'INSERT' then
      if not public.is_owner() then
        raise exception 'Only an owner can create staff profiles';
      end if;
    elsif not public.is_owner() then
      -- Staff may only change their own display name.
      if new.id is distinct from old.id
         or new.role is distinct from old.role
         or new.active is distinct from old.active
         or new.inventory_access is distinct from old.inventory_access
         or new.email is distinct from old.email
         or new.created_at is distinct from old.created_at then
        raise exception 'Only an owner can change roles, access or account status';
      end if;
    end if;
  end if;

  -- Never leave the business without an active owner (any caller except an admin).
  if tg_op = 'UPDATE' and current_user <> 'postgres'
     and old.role = 'owner' and old.active
     and (new.role <> 'owner' or not new.active) then
    select count(*) into remaining from public.profiles
    where role = 'owner' and active = true and id <> old.id;
    if remaining = 0 then
      raise exception 'At least one active owner must remain';
    end if;
  end if;

  if tg_op = 'UPDATE' then
    new.updated_at := public.now_ms();
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_guard on public.profiles;
create trigger profiles_guard before insert or update on public.profiles
for each row execute function public.guard_profile_change();

drop policy if exists profiles_insert on public.profiles;
create policy profiles_insert on public.profiles for insert to authenticated
  with check (public.is_owner());
-- profiles_select (self or owner) and profiles_update (self or owner) stay; the trigger
-- above limits what a non-owner can change on their own row. No delete policy: deletes denied.

-- New sign-ups never become active staff automatically. The owner activates employees
-- from the Employees screen (or /api/employees creates them already active).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, name, email, role, inventory_access, active)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'name', split_part(coalesce(new.email, 'staff'), '@', 1), 'Staff'),
    coalesce(new.email, ''),
    'cashier',
    false,
    false
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

-- =====================================================================
-- 4. Audit log: identity always comes from the session
-- =====================================================================

alter table public.audit_logs add column if not exists source text not null default 'server';

create or replace function public.stamp_audit_identity()
returns trigger
language plpgsql
set search_path = public
as $$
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
  end if;
  return new;
end;
$$;

drop trigger if exists audit_logs_stamp on public.audit_logs;
create trigger audit_logs_stamp before insert on public.audit_logs
for each row execute function public.stamp_audit_identity();

-- =====================================================================
-- 5. Group orders: created only through a server function that prices them
-- =====================================================================

alter table public.group_orders add column if not exists idempotency_key text;
create unique index if not exists group_orders_idempotency_uidx
  on public.group_orders (idempotency_key) where idempotency_key is not null;


create or replace function public.create_group_order(
  p_group_name text,
  p_contact_number text,
  p_location text,
  p_fulfillment text,
  p_pickup_time bigint,
  p_items jsonb,
  p_payment_status text default 'not_paid',
  p_idempotency_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  prof public.profiles%rowtype;
  st public.settings%rowtype;
  item jsonb;
  m public.menu%rowtype;
  qty integer;
  lines jsonb := '[]'::jsonb;
  total integer := 0;
  pieces integer := 0;
  descr text := '';
  ono text;
  gid uuid;
  existing uuid;
  dkey text;
  nowms bigint := public.now_ms();
begin
  select * into prof from public.profiles where id = uid and active = true;
  if prof.id is null then raise exception 'Staff profile required'; end if;

  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into existing from public.group_orders where idempotency_key = p_idempotency_key;
    if existing is not null then
      return (select to_jsonb(g) from public.group_orders g where g.id = existing);
    end if;
  end if;

  if length(trim(coalesce(p_group_name, ''))) = 0 then raise exception 'Group name is required'; end if;
  if p_fulfillment not in ('pickup', 'delivery') then raise exception 'Invalid fulfillment'; end if;
  if p_payment_status not in ('paid', 'not_paid') then raise exception 'Invalid payment status'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 then
    raise exception 'Add at least one menu item';
  end if;

  for item in select * from jsonb_array_elements(p_items)
  loop
    qty := coalesce((item->>'quantity')::integer, 0);
    if qty < 1 or qty > 10000 then raise exception 'Invalid quantity'; end if;
    select * into m from public.menu where id = (item->>'menu_id')::uuid and archived = false;
    if m.id is null then raise exception 'Unknown menu item'; end if;
    total := total + m.price_halalas * qty;
    pieces := pieces + qty;
    descr := descr || case when descr = '' then '' else ', ' end || m.name || ' × ' || qty;
    lines := lines || jsonb_build_array(jsonb_build_object(
      'menu_id', m.id, 'name', m.name, 'quantity', qty,
      'unit_price_halalas', m.price_halalas, 'total_halalas', m.price_halalas * qty));
  end loop;

  select * into st from public.settings where id = 'restaurant';
  ono := public.next_order_number('group_orders', coalesce(nullif(st.group_order_prefix, ''), 'U'));
  dkey := public.business_date_key(coalesce(p_pickup_time, nowms));

  insert into public.group_orders (
    order_number, type, group_name, contact_number, location, food_description, quantity,
    fulfillment, pickup_time, payment_status, status, total_halalas, lines,
    cashier_id, cashier_name, created_at, updated_at, date_key, idempotency_key
  ) values (
    ono, 'group', trim(p_group_name), coalesce(p_contact_number, ''), coalesce(p_location, ''), descr, pieces,
    p_fulfillment, coalesce(p_pickup_time, nowms), p_payment_status, 'pending', total, lines,
    uid, prof.name, nowms, nowms, dkey, nullif(p_idempotency_key, '')
  ) returning id into gid;

  -- Same reporting behaviour as before (Phase 1B replaces this with real payments).
  if p_payment_status = 'paid' and total > 0 then
    perform public.bump_daily_summary(dkey, total, 0, total, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0);
  else
    perform public.bump_daily_summary(dkey, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0);
  end if;

  insert into public.audit_logs (action, message, actor_id, actor_name, actor_role, created_at, meta)
  values ('GROUP_ORDER_CREATED', prof.name || ' created ' || ono, uid, prof.name, prof.role, nowms,
    jsonb_build_object('order_number', ono, 'total', total));

  return (select to_jsonb(g) from public.group_orders g where g.id = gid);
end;
$$;

-- =====================================================================
-- 6. Expenses: one atomic, owner-only, idempotent call
-- =====================================================================

alter table public.expenses add column if not exists idempotency_key text;
create unique index if not exists expenses_idempotency_uidx
  on public.expenses (idempotency_key) where idempotency_key is not null;

create or replace function public.record_expense(
  p_category text,
  p_description text,
  p_amount_halalas integer,
  p_payment_method text,
  p_date_key text,
  p_idempotency_key text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  prof public.profiles%rowtype;
  eid uuid;
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  select * into prof from public.profiles where id = uid;

  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into eid from public.expenses where idempotency_key = p_idempotency_key;
    if eid is not null then return eid; end if;
  end if;

  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  if length(trim(coalesce(p_category, ''))) = 0 then raise exception 'Category is required'; end if;
  if p_date_key !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;
  perform p_date_key::date;

  insert into public.expenses (category, description, amount_halalas, payment_method, date_key,
    created_by, created_by_name, created_at, idempotency_key)
  values (trim(p_category), coalesce(p_description, ''), p_amount_halalas, coalesce(nullif(p_payment_method, ''), 'cash'),
    p_date_key, uid, prof.name, public.now_ms(), nullif(p_idempotency_key, ''))
  returning id into eid;

  perform public.bump_daily_summary(p_date_key, 0, 0, 0, 0, 0, 0, 0, 0, 0, p_amount_halalas, 0, 0, 0, 0);

  insert into public.audit_logs (action, message, actor_id, actor_name, actor_role, created_at, meta)
  values ('EXPENSE_CREATED', prof.name || ' recorded expense ' || coalesce(p_description, ''), uid, prof.name, prof.role,
    public.now_ms(), jsonb_build_object('expense_id', eid::text, 'amount', p_amount_halalas));
  return eid;
end;
$$;

-- =====================================================================
-- New functions: callable by signed-in staff only (each checks permissions itself)
-- =====================================================================

revoke execute on function public.create_group_order(text, text, text, text, bigint, jsonb, text, text) from public, anon;
revoke execute on function public.record_expense(text, text, integer, text, text, text) from public, anon;
revoke execute on function public.is_client_request() from public, anon;
revoke execute on function public.current_aal() from public, anon;
revoke execute on function public.business_date_key(bigint) from public, anon;
revoke execute on function public.guard_profile_change() from public, anon, authenticated;
revoke execute on function public.guard_settings_update() from public, anon, authenticated;
revoke execute on function public.stamp_audit_identity() from public, anon, authenticated;
grant execute on function public.create_group_order(text, text, text, text, bigint, jsonb, text, text) to authenticated;
grant execute on function public.record_expense(text, text, integer, text, text, text) to authenticated;
grant execute on function public.is_client_request() to authenticated;
grant execute on function public.current_aal() to authenticated;
grant execute on function public.business_date_key(bigint) to authenticated;
