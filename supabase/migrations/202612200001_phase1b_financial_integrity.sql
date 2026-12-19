-- Phase 1B: financial integrity (step 1 of 2).
--
-- Additive and compatible with the Phase 1A app: every function the 1A app calls keeps
-- working with the same named arguments. Direct client writes that the 1A app still
-- makes (group order status, purchases) are closed in step 2
-- (202612200002_phase1b_lockdown.sql) after the Phase 1B app is deployed.
--
-- Existing rows are never changed in existing columns. New columns are backfilled.
-- Production: only with the owner's explicit approval, after backup and schema
-- comparison (docs/erp/MIGRATIONS.md). In the SQL Editor wrap in BEGIN; ... COMMIT;

-- =====================================================================
-- 0. Payment methods
-- =====================================================================
-- cash, mada, visa, card (= other cards), apple_pay, bank_transfer, other.
-- 'mobile' is kept so historical rows stay valid; the app no longer offers it.

create or replace function public.valid_payment_method(p_method text)
returns boolean
language sql
immutable
set search_path = public
as $$
  select p_method in ('cash', 'mada', 'visa', 'card', 'apple_pay', 'bank_transfer', 'mobile', 'other');
$$;

alter table public.payments drop constraint if exists payments_payment_method_check;
alter table public.payments add constraint payments_payment_method_check
  check (public.valid_payment_method(payment_method));

-- =====================================================================
-- 1. Payments: direction, shift, business date, link to refunds
-- =====================================================================

alter table public.payments add column if not exists direction text not null default 'in';
alter table public.payments add column if not exists kind text not null default 'sale';
alter table public.payments add column if not exists shift_id uuid references public.shifts (id);
alter table public.payments add column if not exists business_date text;
alter table public.payments add column if not exists idempotency_key text;
alter table public.payments add column if not exists recorded_by_name text not null default '';
alter table public.payments drop constraint if exists payments_direction_check;
alter table public.payments add constraint payments_direction_check check (direction in ('in', 'out'));
alter table public.payments drop constraint if exists payments_kind_check;
alter table public.payments add constraint payments_kind_check
  check (kind in ('sale', 'group_deposit', 'group_payment', 'refund'));
create unique index if not exists payments_idempotency_uidx on public.payments (idempotency_key) where idempotency_key is not null;
create index if not exists payments_shift_idx on public.payments (shift_id);
create index if not exists payments_business_date_idx on public.payments (business_date);
create index if not exists payments_group_idx on public.payments (group_order_id);

-- Backfill: POS payments belong to the shift and business date of their order.
update public.payments p
set shift_id = o.shift_id, business_date = o.date_key
from public.orders o
where p.order_id = o.id and p.shift_id is null and p.business_date is null;
update public.payments
set business_date = public.business_date_key(created_at)
where business_date is null;

-- =====================================================================
-- 2. Refunds: request -> approve/reject -> settle, credit note number
-- =====================================================================

alter table public.refunds alter column original_order_id drop not null;
alter table public.refunds add column if not exists group_order_id uuid references public.group_orders (id);
alter table public.refunds drop constraint if exists refunds_one_source_check;
alter table public.refunds add constraint refunds_one_source_check
  check ((original_order_id is null) <> (group_order_id is null));
alter table public.refunds add column if not exists idempotency_key text;
alter table public.refunds add column if not exists requested_by_name text not null default '';
alter table public.refunds add column if not exists vat_amount_halalas integer not null default 0;
alter table public.refunds add column if not exists ex_vat_halalas integer not null default 0;
alter table public.refunds add column if not exists revenue_reversal boolean not null default true;
alter table public.refunds add column if not exists approved_at bigint;
alter table public.refunds add column if not exists rejected_by uuid;
alter table public.refunds add column if not exists rejected_at bigint;
alter table public.refunds add column if not exists rejection_reason text not null default '';
alter table public.refunds add column if not exists business_date text;
alter table public.refunds add column if not exists settlement_status text not null default 'none';
alter table public.refunds add column if not exists paid_shift_id uuid references public.shifts (id);
alter table public.refunds add column if not exists settled_at bigint;
alter table public.refunds add column if not exists settled_by uuid;
alter table public.refunds add column if not exists settlement_reference text not null default '';
alter table public.refunds drop constraint if exists refunds_settlement_status_check;
alter table public.refunds add constraint refunds_settlement_status_check
  check (settlement_status in ('none', 'awaiting_payout', 'pending_confirmation', 'settled', 'legacy'));
-- New rows only: historical rows may hold any method text.
alter table public.refunds drop constraint if exists refunds_payment_method_check;
alter table public.refunds add constraint refunds_payment_method_check
  check (public.valid_payment_method(payment_method)) not valid;
create unique index if not exists refunds_idempotency_uidx on public.refunds (idempotency_key) where idempotency_key is not null;
create index if not exists refunds_order_idx on public.refunds (original_order_id);
create index if not exists refunds_group_idx on public.refunds (group_order_id);
create index if not exists refunds_status_idx on public.refunds (status, created_at desc);

-- Backfill: refunds approved by the old function are already settled in an unknown way.
update public.refunds
set settlement_status = 'legacy', business_date = public.business_date_key(created_at)
where status = 'approved' and settlement_status = 'none';

-- =====================================================================
-- 3. Group orders: payments separate from fulfilment, revenue on completion
-- =====================================================================

alter table public.group_orders add column if not exists paid_halalas integer not null default 0;
alter table public.group_orders add column if not exists legacy_paid_halalas integer not null default 0;
alter table public.group_orders add column if not exists refunded_halalas integer not null default 0;
alter table public.group_orders add column if not exists vat_amount_halalas integer not null default 0;
alter table public.group_orders add column if not exists revenue_recognized_at bigint;
alter table public.group_orders add column if not exists revenue_date text;
alter table public.group_orders add column if not exists revenue_reversed_at bigint;
alter table public.group_orders add column if not exists completed_at bigint;
alter table public.group_orders add column if not exists completed_by uuid;
alter table public.group_orders add column if not exists cancelled_at bigint;
alter table public.group_orders add column if not exists cancelled_by uuid;
alter table public.group_orders add column if not exists cancel_reason text not null default '';

-- Backfill: legacy 'paid' orders were counted as sales when created (no payment rows exist).
update public.group_orders g
set legacy_paid_halalas = case
      when g.payment_status = 'paid' then g.total_halalas
      when g.payment_status = 'partially_paid' then least(greatest(g.deposit_halalas, 0), g.total_halalas)
      else 0 end,
    revenue_recognized_at = case when g.payment_status = 'paid' then g.created_at end,
    revenue_date = case when g.payment_status = 'paid' then g.date_key end,
    vat_amount_halalas = coalesce((
      select v.vat from public.settings s,
        lateral public.vat_split(g.total_halalas, s.vat_enabled, s.vat_inclusive, s.vat_rate_basis_points) v
      where s.id = 'restaurant'), 0)
where g.paid_halalas = 0 and g.legacy_paid_halalas = 0;
update public.group_orders set paid_halalas = legacy_paid_halalas where paid_halalas = 0 and legacy_paid_halalas > 0;

create or replace function public.group_payment_status(p_total integer, p_paid integer, p_refunded integer)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when p_refunded > 0 and p_refunded >= p_paid then 'refunded'
    when p_refunded > 0 then 'partially_refunded'
    when p_paid <= 0 then 'not_paid'
    when p_paid >= p_total then 'paid'
    else 'partially_paid' end;
$$;

-- =====================================================================
-- 4. Shifts: stored cash breakdown, review, closed shifts are frozen
-- =====================================================================

alter table public.shifts add column if not exists cash_sales_halalas integer;
alter table public.shifts add column if not exists cash_group_payments_halalas integer;
alter table public.shifts add column if not exists cash_in_halalas integer;
alter table public.shifts add column if not exists cash_refunds_halalas integer;
alter table public.shifts add column if not exists cash_expenses_halalas integer;
alter table public.shifts add column if not exists cash_out_halalas integer;
alter table public.shifts add column if not exists electronic_halalas integer;
alter table public.shifts add column if not exists closed_by uuid;
alter table public.shifts add column if not exists reviewed_at bigint;
alter table public.shifts add column if not exists review_note text not null default '';

alter table public.expenses add column if not exists shift_id uuid references public.shifts (id);
create index if not exists expenses_shift_idx on public.expenses (shift_id);

create or replace function public.guard_shift_change()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  allowed constant text[] := array['status', 'approved_by', 'reviewed_at', 'review_note'];
begin
  if old.status in ('closed', 'reviewed') then
    if not (old.status = 'closed' and new.status = 'reviewed'
            and (to_jsonb(new) - allowed) = (to_jsonb(old) - allowed)) then
      raise exception 'A closed shift cannot be changed';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists shifts_guard on public.shifts;
create trigger shifts_guard before update on public.shifts
for each row execute function public.guard_shift_change();

-- Shifts change only through open_shift / close_shift / review_shift.
drop policy if exists shifts_update on public.shifts;
revoke update, delete on public.shifts from authenticated;

-- =====================================================================
-- 5. Settlement reports (Hala terminal / bank), never counted as sales
-- =====================================================================

create table if not exists public.settlement_reports (
  id uuid primary key default gen_random_uuid(),
  source text not null check (source in ('terminal', 'bank')),
  business_date text not null,
  payment_method text not null check (payment_method = 'all' or public.valid_payment_method(payment_method)),
  terminal_id text not null default '',
  reported_gross_halalas integer not null default 0,
  reported_refunds_halalas integer not null default 0 check (reported_refunds_halalas >= 0),
  fees_halalas integer not null default 0 check (fees_halalas >= 0),
  reported_net_halalas integer not null default 0,
  reference text not null default '',
  settlement_date text,
  notes text not null default '',
  idempotency_key text,
  recorded_by uuid,
  recorded_by_name text not null default '',
  created_at bigint not null
);
create unique index if not exists settlement_reports_idempotency_uidx
  on public.settlement_reports (idempotency_key) where idempotency_key is not null;
create index if not exists settlement_reports_date_idx on public.settlement_reports (business_date);
alter table public.settlement_reports enable row level security;
drop policy if exists settlement_select on public.settlement_reports;
create policy settlement_select on public.settlement_reports for select to authenticated using (public.is_owner());
revoke insert, update, delete, truncate on public.settlement_reports from authenticated, anon;

-- =====================================================================
-- 6. Purchases: atomic, numbered, supplier balances
-- =====================================================================

alter table public.purchases add column if not exists idempotency_key text;
alter table public.purchases add column if not exists paid_halalas integer not null default 0;
alter table public.purchases add column if not exists invoice_reference text not null default '';
alter table public.purchases add column if not exists notes text not null default '';
alter table public.purchases add column if not exists created_by_name text not null default '';
create unique index if not exists purchases_idempotency_uidx on public.purchases (idempotency_key) where idempotency_key is not null;
create index if not exists purchases_supplier_idx on public.purchases (supplier_id);

-- Backfill: purchases marked paid before this change count as fully paid.
update public.purchases set paid_halalas = total_halalas where payment_status = 'paid' and paid_halalas = 0;

create table if not exists public.supplier_payments (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid references public.suppliers (id),
  purchase_id uuid references public.purchases (id),
  amount_halalas integer not null check (amount_halalas > 0),
  payment_method text not null check (public.valid_payment_method(payment_method)),
  reference text not null default '',
  business_date text not null,
  idempotency_key text,
  created_by uuid,
  created_by_name text not null default '',
  created_at bigint not null
);
create unique index if not exists supplier_payments_idempotency_uidx
  on public.supplier_payments (idempotency_key) where idempotency_key is not null;
create index if not exists supplier_payments_supplier_idx on public.supplier_payments (supplier_id);
alter table public.supplier_payments enable row level security;
drop policy if exists supplier_payments_select on public.supplier_payments;
create policy supplier_payments_select on public.supplier_payments for select to authenticated using (public.is_owner());
revoke insert, update, delete, truncate on public.supplier_payments from authenticated, anon;

-- =====================================================================
-- 7. Internal helpers (not callable by clients)
-- =====================================================================

create or replace function public.active_staff()
returns public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_prof public.profiles%rowtype;
begin
  select * into v_prof from public.profiles where id = auth.uid() and active = true;
  if v_prof.id is null then raise exception 'Staff profile required'; end if;
  return v_prof;
end;
$$;

create or replace function public.write_audit(p_action text, p_message text, p_actor public.profiles, p_meta jsonb default '{}'::jsonb)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.audit_logs (action, message, actor_id, actor_name, actor_role, created_at, meta)
  values (p_action, p_message, p_actor.id, p_actor.name, p_actor.role, public.now_ms(), coalesce(p_meta, '{}'::jsonb));
$$;

-- How much of an order (POS or group) can still be refunded, overall and for one method.
-- Pending refunds are reserved so that two requests can never exceed what was paid.
create or replace function public.refund_capacity(
  p_order_id uuid,
  p_group_order_id uuid,
  p_method text,
  p_exclude_refund uuid default null
)
returns table (paid integer, committed integer, refundable integer, method_refundable integer)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_paid integer := 0;
  v_method_paid integer := 0;
  v_unknown integer := 0;
  v_rows integer := 0;
  v_committed integer := 0;
  v_method_committed integer := 0;
  v_order public.orders%rowtype;
  v_group public.group_orders%rowtype;
begin
  if p_order_id is not null then
    select * into v_order from public.orders where id = p_order_id;
    select count(*), coalesce(sum(amount_halalas), 0),
           coalesce(sum(amount_halalas) filter (where payment_method = p_method), 0)
      into v_rows, v_paid, v_method_paid
    from public.payments
    where order_id = p_order_id and direction = 'in' and status = 'completed';
    if v_rows = 0 then
      -- Sale recorded before payment rows existed: method unknown.
      v_paid := coalesce(v_order.total_halalas, 0);
      v_unknown := v_paid;
    end if;
  else
    select * into v_group from public.group_orders where id = p_group_order_id;
    select coalesce(sum(amount_halalas), 0),
           coalesce(sum(amount_halalas) filter (where payment_method = p_method), 0)
      into v_paid, v_method_paid
    from public.payments
    where group_order_id = p_group_order_id and direction = 'in' and status = 'completed';
    v_unknown := coalesce(v_group.legacy_paid_halalas, 0);
    v_paid := v_paid + v_unknown;
  end if;

  select coalesce(sum(r.amount_halalas), 0),
         coalesce(sum(r.amount_halalas) filter (where r.payment_method = p_method), 0)
    into v_committed, v_method_committed
  from public.refunds r
  where r.status in ('pending', 'approved')
    and (p_exclude_refund is null or r.id <> p_exclude_refund)
    and ((p_order_id is not null and r.original_order_id = p_order_id)
      or (p_group_order_id is not null and r.group_order_id = p_group_order_id));

  paid := v_paid;
  committed := v_committed;
  refundable := greatest(v_paid - v_committed, 0);
  method_refundable := least(refundable, greatest(v_method_paid + v_unknown - v_method_committed, 0));
  return next;
end;
$$;

-- Records the cash or electronic payout of an approved refund.
create or replace function public.settle_refund_internal(
  p_refund_id uuid,
  p_shift_id uuid,
  p_reference text,
  p_actor public.profiles
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ref public.refunds%rowtype;
  v_nowms bigint := public.now_ms();
begin
  select * into v_ref from public.refunds where id = p_refund_id for update;
  if v_ref.settlement_status = 'settled' then return; end if;
  if v_ref.payment_method = 'cash' and p_shift_id is null then
    raise exception 'Open a shift to pay out a cash refund';
  end if;
  insert into public.payments (
    order_id, group_order_id, amount_halalas, payment_method, provider, transaction_reference,
    status, terminal_id, cashier_id, created_at, direction, kind, shift_id, business_date,
    refund_id, recorded_by_name
  ) values (
    v_ref.original_order_id, v_ref.group_order_id, v_ref.amount_halalas, v_ref.payment_method, '',
    coalesce(p_reference, ''), 'completed',
    coalesce((select terminal_id from public.shifts where id = p_shift_id), 'POS-01'),
    p_actor.id, v_nowms, 'out', 'refund', p_shift_id, public.business_date_key(v_nowms),
    v_ref.id, p_actor.name
  );
  update public.refunds set
    settlement_status = 'settled',
    paid_shift_id = p_shift_id,
    settled_at = v_nowms,
    settled_by = p_actor.id,
    settlement_reference = coalesce(p_reference, '')
  where id = v_ref.id;
  perform public.write_audit('REFUND_SETTLED', p_actor.name || ' paid out ' || v_ref.refund_number, p_actor,
    jsonb_build_object('refund_number', v_ref.refund_number, 'amount', v_ref.amount_halalas,
      'method', v_ref.payment_method, 'shift_id', p_shift_id));
end;
$$;

-- payments.refund_id is added after refunds exist (forward reference above is resolved here).
alter table public.payments add column if not exists refund_id uuid references public.refunds (id);
create unique index if not exists payments_refund_uidx on public.payments (refund_id) where refund_id is not null;

-- Approves a pending refund: VAT split, credit-note date, order status, payout.
create or replace function public.apply_refund_approval(p_refund_id uuid, p_pay_from_shift uuid, p_actor public.profiles)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ref public.refunds%rowtype;
  v_order public.orders%rowtype;
  v_group public.group_orders%rowtype;
  v_cap record;
  v_base_total integer;
  v_base_vat integer;
  v_prior_amount integer;
  v_prior_vat integer;
  v_vat integer;
  v_reversal boolean;
  v_shift uuid;
  v_nowms bigint := public.now_ms();
  v_today text := public.business_date_key();
  v_approved_total integer;
begin
  select * into v_ref from public.refunds where id = p_refund_id;
  if v_ref.id is null then raise exception 'Unknown refund'; end if;
  -- Lock the order first (same order as create_refund), then the refund.
  if v_ref.original_order_id is not null then
    select * into v_order from public.orders where id = v_ref.original_order_id for update;
  else
    select * into v_group from public.group_orders where id = v_ref.group_order_id for update;
  end if;
  select * into v_ref from public.refunds where id = p_refund_id for update;
  if v_ref.status = 'approved' then return; end if;
  if v_ref.status <> 'pending' then raise exception 'This refund was already rejected'; end if;

  select * into v_cap from public.refund_capacity(v_ref.original_order_id, v_ref.group_order_id, v_ref.payment_method, v_ref.id);
  if v_ref.amount_halalas > v_cap.refundable then
    raise exception 'Refund is more than the amount still refundable (% halalas)', v_cap.refundable;
  end if;

  if v_ref.original_order_id is not null then
    v_reversal := true;
    v_base_total := v_order.total_halalas;
    v_base_vat := v_order.vat_amount_halalas;
  else
    v_reversal := v_group.revenue_recognized_at is not null and v_group.revenue_reversed_at is null;
    v_base_total := v_group.total_halalas;
    v_base_vat := v_group.vat_amount_halalas;
  end if;

  v_vat := 0;
  if v_reversal and v_base_total > 0 then
    select coalesce(sum(amount_halalas), 0), coalesce(sum(vat_amount_halalas), 0)
      into v_prior_amount, v_prior_vat
    from public.refunds
    where status = 'approved' and revenue_reversal
      and ((v_ref.original_order_id is not null and original_order_id = v_ref.original_order_id)
        or (v_ref.group_order_id is not null and group_order_id = v_ref.group_order_id));
    if v_prior_amount + v_ref.amount_halalas >= v_base_total then
      v_vat := greatest(v_base_vat - v_prior_vat, 0);      -- last refund takes the rounding remainder
    else
      v_vat := round(v_ref.amount_halalas::numeric * v_base_vat / v_base_total)::integer;
    end if;
  end if;

  update public.refunds set
    status = 'approved',
    approved_by = p_actor.id,
    approved_at = v_nowms,
    business_date = v_today,
    revenue_reversal = v_reversal,
    vat_amount_halalas = v_vat,
    ex_vat_halalas = v_ref.amount_halalas - v_vat,
    settlement_status = case when v_ref.payment_method = 'cash' then 'awaiting_payout' else 'pending_confirmation' end
  where id = v_ref.id;

  select coalesce(sum(amount_halalas), 0) into v_approved_total
  from public.refunds
  where status = 'approved'
    and ((v_ref.original_order_id is not null and original_order_id = v_ref.original_order_id)
      or (v_ref.group_order_id is not null and group_order_id = v_ref.group_order_id));

  if v_ref.original_order_id is not null then
    update public.orders set
      status = case when v_approved_total >= v_cap.paid then 'refunded' else 'partially_refunded' end,
      updated_at = v_nowms
    where id = v_order.id;
  else
    update public.group_orders set
      refunded_halalas = v_approved_total,
      payment_status = public.group_payment_status(total_halalas, paid_halalas, v_approved_total),
      balance_halalas = case when status = 'cancelled' then 0
                             else greatest(total_halalas - paid_halalas + v_approved_total, 0) end,
      updated_at = v_nowms
    where id = v_group.id;
  end if;

  -- Legacy daily summary: refunds of recognised sales on the day the credit note is issued.
  if v_reversal then
    perform public.bump_daily_summary(v_today, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, v_ref.amount_halalas, 0);
  end if;

  perform public.write_audit('REFUND_APPROVED', p_actor.name || ' approved ' || v_ref.refund_number, p_actor,
    jsonb_build_object('refund_number', v_ref.refund_number, 'amount', v_ref.amount_halalas,
      'order_number', coalesce(v_order.order_number, v_group.order_number), 'vat', v_vat));

  -- Cash is paid from an open drawer now if there is one; cards wait for confirmation.
  if v_ref.payment_method = 'cash' then
    v_shift := coalesce(
      (select id from public.shifts where id = p_pay_from_shift and status = 'open'),
      public.current_open_shift(v_ref.requested_by),
      public.current_open_shift(p_actor.id));
    if v_shift is not null then
      perform public.settle_refund_internal(v_ref.id, v_shift, '', p_actor);
    end if;
  end if;
end;
$$;

-- Creates a refund request for a POS order or a group order.
create or replace function public.request_refund_internal(
  p_order_id uuid,
  p_group_order_id uuid,
  p_amount_halalas integer,
  p_reason_code text,
  p_reason_note text,
  p_payment_method text,
  p_idempotency_key text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles := public.active_staff();
  v_order public.orders%rowtype;
  v_group public.group_orders%rowtype;
  v_cap record;
  v_existing public.refunds%rowtype;
  v_rid uuid;
  v_rno text;
  v_method text := coalesce(nullif(p_payment_method, ''), 'cash');
  v_reason text := coalesce(nullif(p_reason_code, ''), 'other');
begin
  if p_order_id is not null then
    select * into v_order from public.orders where id = p_order_id for update;
    if v_order.id is null then raise exception 'Unknown order'; end if;
  else
    select * into v_group from public.group_orders where id = p_group_order_id for update;
    if v_group.id is null then raise exception 'Unknown order'; end if;
  end if;

  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select * into v_existing from public.refunds where idempotency_key = p_idempotency_key;
    if v_existing.id is not null then
      if v_existing.original_order_id is distinct from p_order_id
         or v_existing.group_order_id is distinct from p_group_order_id then
        raise exception 'Idempotency key already used for another refund';
      end if;
      return v_existing.id;
    end if;
  end if;

  if p_order_id is not null and v_order.status not in ('completed', 'paid', 'partially_refunded') then
    raise exception 'Order cannot be refunded';
  end if;
  if not public.valid_payment_method(v_method) then raise exception 'Unsupported payment method'; end if;
  if v_reason not in ('wrong_item', 'quality', 'customer_cancelled', 'duplicate_charge', 'overcharge', 'other') then
    raise exception 'Invalid refund reason';
  end if;
  if length(trim(coalesce(p_reason_note, ''))) = 0 then raise exception 'A refund reason is required'; end if;
  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Invalid refund amount'; end if;

  select * into v_cap from public.refund_capacity(p_order_id, p_group_order_id, v_method);
  if p_amount_halalas > v_cap.refundable then
    raise exception 'Refund is more than the amount still refundable (% halalas)', v_cap.refundable;
  end if;
  if p_amount_halalas > v_cap.method_refundable then
    raise exception 'Refund is more than was paid by this method (% halalas)', v_cap.method_refundable;
  end if;

  v_rno := public.next_order_number('refunds', 'CN');
  insert into public.refunds (
    original_order_id, group_order_id, refund_number, amount_halalas, reason_code, reason_note,
    requested_by, requested_by_name, payment_method, status, created_at, idempotency_key
  ) values (
    p_order_id, p_group_order_id, v_rno, p_amount_halalas, v_reason, trim(p_reason_note),
    v_prof.id, v_prof.name, v_method, 'pending', public.now_ms(), nullif(p_idempotency_key, '')
  ) returning id into v_rid;

  perform public.write_audit('REFUND_REQUESTED', v_prof.name || ' requested refund ' || v_rno, v_prof,
    jsonb_build_object('refund_number', v_rno, 'amount', p_amount_halalas,
      'order_number', coalesce(v_order.order_number, v_group.order_number)));

  if public.is_owner() then
    perform public.apply_refund_approval(v_rid, null, v_prof);
  end if;
  return v_rid;
end;
$$;

-- =====================================================================
-- 8. Refund API (replaces the broken create_refund / approve_refund)
-- =====================================================================

drop function if exists public.create_refund(uuid, integer, text, text, text);
create or replace function public.create_refund(
  p_order_id uuid,
  p_amount_halalas integer,
  p_reason_code text,
  p_reason_note text,
  p_payment_method text default 'cash',
  p_idempotency_key text default null
)
returns uuid
language sql
security definer
set search_path = public
as $$
  select public.request_refund_internal(p_order_id, null, p_amount_halalas, p_reason_code, p_reason_note,
    p_payment_method, p_idempotency_key);
$$;

create or replace function public.create_group_refund(
  p_group_order_id uuid,
  p_amount_halalas integer,
  p_reason_code text,
  p_reason_note text,
  p_payment_method text,
  p_idempotency_key text default null
)
returns uuid
language sql
security definer
set search_path = public
as $$
  select public.request_refund_internal(null, p_group_order_id, p_amount_halalas, p_reason_code, p_reason_note,
    p_payment_method, p_idempotency_key);
$$;

drop function if exists public.approve_refund(uuid);
create or replace function public.approve_refund(p_refund_id uuid, p_pay_from_shift uuid default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_owner() then raise exception 'Owner approval required'; end if;
  perform public.apply_refund_approval(p_refund_id, p_pay_from_shift, public.active_staff());
end;
$$;

create or replace function public.reject_refund(p_refund_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles;
  v_ref public.refunds%rowtype;
begin
  if not public.is_owner() then raise exception 'Owner approval required'; end if;
  v_prof := public.active_staff();
  if length(trim(coalesce(p_reason, ''))) = 0 then raise exception 'A reason is required'; end if;
  select * into v_ref from public.refunds where id = p_refund_id for update;
  if v_ref.id is null then raise exception 'Unknown refund'; end if;
  if v_ref.status = 'rejected' then return; end if;
  if v_ref.status <> 'pending' then raise exception 'Only pending refunds can be rejected'; end if;
  update public.refunds set
    status = 'rejected', rejected_by = v_prof.id, rejected_at = public.now_ms(), rejection_reason = trim(p_reason)
  where id = v_ref.id;
  perform public.write_audit('REFUND_REJECTED', v_prof.name || ' rejected ' || v_ref.refund_number, v_prof,
    jsonb_build_object('refund_number', v_ref.refund_number, 'reason', trim(p_reason)));
end;
$$;

-- Cash: the caller pays it from their open shift. Card/other: confirms the terminal or bank
-- processed it (with its reference). Only then is the refund marked settled.
create or replace function public.confirm_refund_settlement(p_refund_id uuid, p_reference text default '')
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles := public.active_staff();
  v_ref public.refunds%rowtype;
  v_shift uuid;
begin
  select * into v_ref from public.refunds where id = p_refund_id for update;
  if v_ref.id is null then raise exception 'Unknown refund'; end if;
  if v_ref.status <> 'approved' then raise exception 'Refund is not approved'; end if;
  if v_ref.settlement_status = 'settled' then return; end if;
  if v_ref.settlement_status not in ('awaiting_payout', 'pending_confirmation') then
    raise exception 'This refund cannot be settled here';
  end if;
  v_shift := public.current_open_shift(v_prof.id);
  if v_ref.payment_method <> 'cash' and length(trim(coalesce(p_reference, ''))) = 0 then
    raise exception 'Enter the terminal or bank reference';
  end if;
  perform public.settle_refund_internal(v_ref.id, v_shift, trim(coalesce(p_reference, '')), v_prof);
end;
$$;

-- =====================================================================
-- 9. POS sale: new methods, payments carry shift and business date
-- =====================================================================

create or replace function public.finalize_sale(
  p_items jsonb,
  p_payments jsonb,
  p_discount_halalas integer default 0,
  p_idempotency_key text default null,
  p_terminal_id text default 'POS-01',
  p_discount_reason text default ''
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
$$;

-- =====================================================================
-- 10. Group orders: create with deposit, payments, completion, cancellation
-- =====================================================================

-- Records one customer payment on a group order (inside the caller's transaction).
create or replace function public.group_payment_internal(
  p_group_order_id uuid,
  p_amount_halalas integer,
  p_method text,
  p_reference text,
  p_idempotency_key text,
  p_prof public.profiles
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_group public.group_orders%rowtype;
  v_sid uuid;
  v_pid uuid;
  v_nowms bigint := public.now_ms();
  v_method text := coalesce(p_method, '');
  v_paid integer;
begin
  select * into v_group from public.group_orders where id = p_group_order_id for update;
  if v_group.id is null then raise exception 'Unknown order'; end if;

  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_pid from public.payments where idempotency_key = p_idempotency_key;
    if v_pid is not null then return v_pid; end if;
  end if;

  if v_group.status = 'cancelled' then raise exception 'Order is cancelled'; end if;
  if not public.valid_payment_method(v_method) or v_method = 'mobile' then
    raise exception 'Unsupported payment method';
  end if;
  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  if p_amount_halalas > v_group.total_halalas - v_group.paid_halalas then
    raise exception 'Payment is more than the balance due (% halalas)', v_group.total_halalas - v_group.paid_halalas;
  end if;
  v_sid := public.current_open_shift(p_prof.id);
  if v_method = 'cash' and v_sid is null then raise exception 'Open a shift before taking cash'; end if;

  insert into public.payments (
    group_order_id, amount_halalas, payment_method, provider, transaction_reference, status,
    terminal_id, cashier_id, created_at, direction, kind, shift_id, business_date, idempotency_key, recorded_by_name
  ) values (
    v_group.id, p_amount_halalas, v_method, '', coalesce(p_reference, ''), 'completed',
    coalesce((select terminal_id from public.shifts where id = v_sid), 'POS-01'), p_prof.id, v_nowms,
    'in', case when v_group.paid_halalas = 0 then 'group_deposit' else 'group_payment' end,
    v_sid, public.business_date_key(v_nowms), nullif(p_idempotency_key, ''), p_prof.name
  ) returning id into v_pid;

  v_paid := v_group.paid_halalas + p_amount_halalas;
  update public.group_orders set
    paid_halalas = v_paid,
    deposit_halalas = case when v_group.paid_halalas = 0 then p_amount_halalas else deposit_halalas end,
    balance_halalas = greatest(total_halalas - v_paid + refunded_halalas, 0),
    payment_status = public.group_payment_status(total_halalas, v_paid, refunded_halalas),
    updated_at = v_nowms
  where id = v_group.id;

  perform public.write_audit('GROUP_PAYMENT_RECORDED',
    p_prof.name || ' recorded ' || v_method || ' payment on ' || v_group.order_number, p_prof,
    jsonb_build_object('order_number', v_group.order_number, 'amount', p_amount_halalas, 'method', v_method));
  return v_pid;
end;
$$;

create or replace function public.record_group_payment(
  p_group_order_id uuid,
  p_amount_halalas integer,
  p_method text,
  p_reference text default '',
  p_idempotency_key text default null
)
returns uuid
language sql
security definer
set search_path = public
as $$
  select public.group_payment_internal(p_group_order_id, p_amount_halalas, p_method, p_reference,
    p_idempotency_key, public.active_staff());
$$;

drop function if exists public.create_group_order(text, text, text, text, bigint, jsonb, text, text);
create or replace function public.create_group_order(
  p_group_name text,
  p_contact_number text,
  p_location text,
  p_fulfillment text,
  p_pickup_time bigint,
  p_items jsonb,
  p_payment_status text default 'not_paid',
  p_idempotency_key text default null,
  p_deposit_halalas integer default 0,
  p_deposit_method text default null,
  p_deposit_reference text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles := public.active_staff();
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
  v_deposit integer := greatest(coalesce(p_deposit_halalas, 0), 0);
  v_method text := p_deposit_method;
  v_vat integer;
begin
  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into existing from public.group_orders where idempotency_key = p_idempotency_key;
    if existing is not null then
      return (select to_jsonb(g) from public.group_orders g where g.id = existing);
    end if;
  end if;

  if length(trim(coalesce(p_group_name, ''))) = 0 then raise exception 'Group name is required'; end if;
  if p_fulfillment not in ('pickup', 'delivery') then raise exception 'Invalid fulfillment'; end if;
  if p_payment_status not in ('paid', 'not_paid', 'partially_paid') then raise exception 'Invalid payment status'; end if;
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

  -- Phase 1A app sends only 'paid' (no amount or method): record the full total as 'other'.
  if p_payment_status = 'paid' and v_deposit = 0 then
    v_deposit := total;
    v_method := coalesce(v_method, 'other');
  end if;
  if v_deposit > total then raise exception 'Deposit cannot be more than the total'; end if;
  if v_deposit > 0 and v_method is null then raise exception 'Choose a payment method'; end if;

  select * into st from public.settings where id = 'restaurant';
  select v.vat into v_vat from public.vat_split(total, st.vat_enabled, st.vat_inclusive, st.vat_rate_basis_points) v;
  ono := public.next_order_number('group_orders', coalesce(nullif(st.group_order_prefix, ''), 'U'));
  dkey := public.business_date_key(coalesce(p_pickup_time, nowms));

  insert into public.group_orders (
    order_number, type, group_name, contact_number, location, food_description, quantity,
    fulfillment, pickup_time, payment_status, status, total_halalas, lines,
    cashier_id, cashier_name, created_at, updated_at, date_key, idempotency_key,
    balance_halalas, vat_amount_halalas
  ) values (
    ono, 'group', trim(p_group_name), coalesce(p_contact_number, ''), coalesce(p_location, ''), descr, pieces,
    p_fulfillment, coalesce(p_pickup_time, nowms), 'not_paid', 'pending', total, lines,
    v_prof.id, v_prof.name, nowms, nowms, dkey, nullif(p_idempotency_key, ''),
    total, coalesce(v_vat, 0)
  ) returning id into gid;

  -- Counted as an order now; counted as revenue when completed (complete_group_order).
  perform public.bump_daily_summary(dkey, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0);
  perform public.write_audit('GROUP_ORDER_CREATED', v_prof.name || ' created ' || ono, v_prof,
    jsonb_build_object('order_number', ono, 'total', total));

  if v_deposit > 0 then
    perform public.group_payment_internal(gid, v_deposit, v_method, p_deposit_reference,
      case when p_idempotency_key is null then null else p_idempotency_key || ':deposit' end, v_prof);
  end if;

  return (select to_jsonb(g) from public.group_orders g where g.id = gid);
end;
$$;

-- Fulfilment done: revenue is recognised on the completion date (once).
create or replace function public.complete_group_order(p_group_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles := public.active_staff();
  v_group public.group_orders%rowtype;
  v_nowms bigint := public.now_ms();
  v_today text := public.business_date_key(v_nowms);
begin
  select * into v_group from public.group_orders where id = p_group_order_id for update;
  if v_group.id is null then raise exception 'Unknown order'; end if;
  if v_group.status = 'completed' then return to_jsonb(v_group); end if;
  if v_group.status <> 'pending' then raise exception 'Only pending orders can be completed'; end if;
  update public.group_orders set
    status = 'completed', completed_at = v_nowms, completed_by = v_prof.id, updated_at = v_nowms,
    revenue_recognized_at = coalesce(revenue_recognized_at, v_nowms),
    revenue_date = coalesce(revenue_date, v_today)
  where id = v_group.id;
  if v_group.revenue_recognized_at is null then
    perform public.bump_daily_summary(v_today, v_group.total_halalas, 0, v_group.total_halalas,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
  end if;
  perform public.write_audit('GROUP_ORDER_COMPLETED', v_prof.name || ' completed ' || v_group.order_number, v_prof,
    jsonb_build_object('order_number', v_group.order_number, 'total', v_group.total_halalas));
  return (select to_jsonb(g) from public.group_orders g where g.id = v_group.id);
end;
$$;

-- Cancels a pending order. Money already received stays as customer credit until an
-- owner-approved refund (create_group_refund) returns it.
create or replace function public.cancel_group_order(p_group_order_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles := public.active_staff();
  v_group public.group_orders%rowtype;
  v_nowms bigint := public.now_ms();
  v_today text := public.business_date_key(v_nowms);
begin
  if length(trim(coalesce(p_reason, ''))) = 0 then raise exception 'A reason is required'; end if;
  select * into v_group from public.group_orders where id = p_group_order_id for update;
  if v_group.id is null then raise exception 'Unknown order'; end if;
  if v_group.status = 'cancelled' then return to_jsonb(v_group); end if;
  if v_group.status <> 'pending' then raise exception 'Only pending orders can be cancelled'; end if;
  if v_group.paid_halalas > 0 and not public.is_owner() then
    raise exception 'Owner approval required to cancel a paid order';
  end if;
  update public.group_orders set
    status = 'cancelled', cancelled_at = v_nowms, cancelled_by = v_prof.id, cancel_reason = trim(p_reason),
    balance_halalas = 0, updated_at = v_nowms,
    revenue_reversed_at = case when revenue_recognized_at is not null then v_nowms end
  where id = v_group.id;
  -- Legacy 'paid' orders were counted as sales when created: reverse on the cancellation date.
  if v_group.revenue_recognized_at is not null then
    perform public.bump_daily_summary(v_today, -v_group.total_halalas, 0, -v_group.total_halalas,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
  end if;
  perform public.write_audit('GROUP_ORDER_CANCELLED', v_prof.name || ' cancelled ' || v_group.order_number, v_prof,
    jsonb_build_object('order_number', v_group.order_number, 'reason', trim(p_reason),
      'paid', v_group.paid_halalas - v_group.refunded_halalas));
  return (select to_jsonb(g) from public.group_orders g where g.id = v_group.id);
end;
$$;

-- =====================================================================
-- 11. Cash closing
-- =====================================================================

create or replace function public.shift_cash_breakdown(p_shift_id uuid)
returns table (
  opening integer, cash_sales integer, cash_group_payments integer, cash_in integer,
  cash_refunds integer, cash_expenses integer, cash_out integer, electronic integer, expected integer
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_shift public.shifts%rowtype;
begin
  select * into v_shift from public.shifts where id = p_shift_id;
  opening := v_shift.opening_cash_halalas;
  select coalesce(sum(amount_halalas) filter (where direction = 'in' and kind = 'sale' and payment_method = 'cash'), 0),
         coalesce(sum(amount_halalas) filter (where direction = 'in' and kind in ('group_deposit', 'group_payment') and payment_method = 'cash'), 0),
         coalesce(sum(amount_halalas) filter (where direction = 'out' and payment_method = 'cash'), 0),
         coalesce(sum(amount_halalas) filter (where direction = 'in' and payment_method <> 'cash'), 0)
         - coalesce(sum(amount_halalas) filter (where direction = 'out' and payment_method <> 'cash'), 0)
    into cash_sales, cash_group_payments, cash_refunds, electronic
  from public.payments
  where shift_id = p_shift_id and status = 'completed';
  select coalesce(sum(amount_halalas) filter (where type = 'cash_in'), 0),
         coalesce(sum(amount_halalas) filter (where type = 'cash_out'), 0)
    into cash_in, cash_out
  from public.cash_movements where shift_id = p_shift_id;
  select coalesce(sum(amount_halalas), 0) into cash_expenses
  from public.expenses where shift_id = p_shift_id and payment_method = 'cash';
  expected := opening + cash_sales + cash_group_payments + cash_in - cash_refunds - cash_expenses - cash_out;
  return next;
end;
$$;

create or replace function public.close_shift(p_actual_cash_halalas integer, p_note text default '')
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles;
  v_sid uuid;
  v_b record;
  v_diff integer;
begin
  if not public.is_staff() then raise exception 'Not signed in'; end if;
  v_prof := public.active_staff();
  if p_actual_cash_halalas is null or p_actual_cash_halalas < 0 then raise exception 'Enter the counted cash'; end if;
  v_sid := public.current_open_shift(v_prof.id);
  if v_sid is null then raise exception 'No open shift'; end if;
  perform 1 from public.shifts where id = v_sid for update;
  select * into v_b from public.shift_cash_breakdown(v_sid);
  v_diff := p_actual_cash_halalas - v_b.expected;
  if v_diff <> 0 and length(trim(coalesce(p_note, ''))) = 0 then
    raise exception 'A note is required when cash does not match';
  end if;
  update public.shifts set
    closed_at = public.now_ms(),
    closed_by = v_prof.id,
    expected_cash_halalas = v_b.expected,
    actual_cash_halalas = p_actual_cash_halalas,
    cash_difference_halalas = v_diff,
    cash_sales_halalas = v_b.cash_sales,
    cash_group_payments_halalas = v_b.cash_group_payments,
    cash_in_halalas = v_b.cash_in,
    cash_refunds_halalas = v_b.cash_refunds,
    cash_expenses_halalas = v_b.cash_expenses,
    cash_out_halalas = v_b.cash_out,
    electronic_halalas = v_b.electronic,
    status = 'closed',
    closing_note = coalesce(p_note, '')
  where id = v_sid;
  perform public.write_audit('SHIFT_CLOSED', v_prof.name || ' closed shift', v_prof,
    jsonb_build_object('shift_id', v_sid, 'expected', v_b.expected, 'actual', p_actual_cash_halalas, 'difference', v_diff));
  return v_sid;
end;
$$;

create or replace function public.review_shift(p_shift_id uuid, p_note text default '')
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles;
  v_shift public.shifts%rowtype;
begin
  if not public.is_owner() then raise exception 'Owner approval required'; end if;
  v_prof := public.active_staff();
  select * into v_shift from public.shifts where id = p_shift_id for update;
  if v_shift.id is null then raise exception 'Unknown shift'; end if;
  if v_shift.status = 'reviewed' then return; end if;
  if v_shift.status <> 'closed' then raise exception 'Close the shift before review'; end if;
  if coalesce(v_shift.cash_difference_halalas, 0) <> 0 and length(trim(coalesce(p_note, ''))) = 0 then
    raise exception 'A note is required when cash does not match';
  end if;
  update public.shifts set
    status = 'reviewed', approved_by = v_prof.id, reviewed_at = public.now_ms(), review_note = coalesce(p_note, '')
  where id = p_shift_id;
  perform public.write_audit('SHIFT_REVIEWED', v_prof.name || ' reviewed shift of ' || v_shift.cashier_name, v_prof,
    jsonb_build_object('shift_id', p_shift_id, 'difference', v_shift.cash_difference_halalas));
end;
$$;

-- Expenses may be paid from an open cash drawer (then they reduce expected cash).
drop function if exists public.record_expense(text, text, integer, text, text, text);
create or replace function public.record_expense(
  p_category text,
  p_description text,
  p_amount_halalas integer,
  p_payment_method text,
  p_date_key text,
  p_idempotency_key text default null,
  p_shift_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles;
  v_eid uuid;
  v_method text := coalesce(nullif(p_payment_method, ''), 'cash');
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  v_prof := public.active_staff();

  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_eid from public.expenses where idempotency_key = p_idempotency_key;
    if v_eid is not null then return v_eid; end if;
  end if;

  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  if length(trim(coalesce(p_category, ''))) = 0 then raise exception 'Category is required'; end if;
  if p_date_key !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;
  perform p_date_key::date;
  if p_shift_id is not null then
    if v_method <> 'cash' then raise exception 'Only cash expenses can be paid from a shift'; end if;
    perform 1 from public.shifts where id = p_shift_id and status = 'open' for update;
    if not found then raise exception 'That shift is not open'; end if;
  end if;

  insert into public.expenses (category, description, amount_halalas, payment_method, date_key,
    created_by, created_by_name, created_at, idempotency_key, shift_id)
  values (trim(p_category), coalesce(p_description, ''), p_amount_halalas, v_method,
    p_date_key, v_prof.id, v_prof.name, public.now_ms(), nullif(p_idempotency_key, ''), p_shift_id)
  returning id into v_eid;

  perform public.bump_daily_summary(p_date_key, 0, 0, 0, 0, 0, 0, 0, 0, 0, p_amount_halalas, 0, 0, 0, 0);
  perform public.write_audit('EXPENSE_CREATED', v_prof.name || ' recorded expense ' || coalesce(p_description, ''), v_prof,
    jsonb_build_object('expense_id', v_eid::text, 'amount', p_amount_halalas, 'shift_id', p_shift_id));
  return v_eid;
end;
$$;

-- =====================================================================
-- 12. Electronic settlement reports and reconciliation
-- =====================================================================

create or replace function public.record_settlement_report(
  p_source text,
  p_business_date text,
  p_payment_method text,
  p_terminal_id text,
  p_reported_gross_halalas integer,
  p_reported_refunds_halalas integer,
  p_fees_halalas integer,
  p_reported_net_halalas integer,
  p_reference text default '',
  p_settlement_date text default null,
  p_notes text default '',
  p_idempotency_key text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles;
  v_id uuid;
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  v_prof := public.active_staff();
  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_id from public.settlement_reports where idempotency_key = p_idempotency_key;
    if v_id is not null then return v_id; end if;
  end if;
  if p_source not in ('terminal', 'bank') then raise exception 'Invalid source'; end if;
  if p_business_date !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;
  perform p_business_date::date;
  if p_settlement_date is not null and p_settlement_date <> '' then
    if p_settlement_date !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;
    perform p_settlement_date::date;
  end if;
  if p_payment_method <> 'all' and (not public.valid_payment_method(p_payment_method) or p_payment_method = 'cash') then
    raise exception 'Choose an electronic payment method';
  end if;
  if coalesce(p_reported_refunds_halalas, 0) < 0 or coalesce(p_fees_halalas, 0) < 0 then
    raise exception 'Amounts cannot be negative';
  end if;
  insert into public.settlement_reports (
    source, business_date, payment_method, terminal_id, reported_gross_halalas, reported_refunds_halalas,
    fees_halalas, reported_net_halalas, reference, settlement_date, notes, idempotency_key,
    recorded_by, recorded_by_name, created_at
  ) values (
    p_source, p_business_date, p_payment_method, coalesce(p_terminal_id, ''), coalesce(p_reported_gross_halalas, 0),
    coalesce(p_reported_refunds_halalas, 0), coalesce(p_fees_halalas, 0), coalesce(p_reported_net_halalas, 0),
    coalesce(p_reference, ''), nullif(p_settlement_date, ''), coalesce(p_notes, ''), nullif(p_idempotency_key, ''),
    v_prof.id, v_prof.name, public.now_ms()
  ) returning id into v_id;
  perform public.write_audit('SETTLEMENT_RECORDED', v_prof.name || ' recorded ' || p_source || ' settlement for ' || p_business_date,
    v_prof, jsonb_build_object('id', v_id, 'method', p_payment_method, 'net', p_reported_net_halalas));
  return v_id;
end;
$$;

-- Compares what the system recorded with what the terminal / bank reported, per day and method.
-- Settlements are only compared; they never change sales or payment totals.
create or replace function public.electronic_reconciliation(p_from text, p_to text)
returns table (
  business_date text, payment_method text,
  system_received integer, system_refunded integer, system_net integer,
  reported_gross integer, reported_refunds integer, fees integer, reported_net integer,
  difference integer, reports integer
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  return query
  with base as (
    select p.business_date bd, p.payment_method pm, p.direction dir, p.amount_halalas amt
    from public.payments p
    where p.status = 'completed' and p.payment_method <> 'cash'
      and p.business_date between p_from and p_to
  ), sys as (
    -- per method, plus an 'all' line for reports that cover every card type and bank
    -- transfers ('other' and the old 'mobile' have no terminal or bank behind them)
    select bd, pm,
           coalesce(sum(amt) filter (where dir = 'in'), 0)::integer rin,
           coalesce(sum(amt) filter (where dir = 'out'), 0)::integer rout
    from base group by 1, 2
    union all
    select bd, 'all',
           coalesce(sum(amt) filter (where dir = 'in'), 0)::integer,
           coalesce(sum(amt) filter (where dir = 'out'), 0)::integer
    from base where pm in ('mada', 'visa', 'card', 'apple_pay', 'bank_transfer') group by 1
  ), rep as (
    select s.business_date bd, s.payment_method pm,
           sum(s.reported_gross_halalas)::integer g, sum(s.reported_refunds_halalas)::integer r,
           sum(s.fees_halalas)::integer f, sum(s.reported_net_halalas)::integer n, count(*)::integer c
    from public.settlement_reports s
    where s.business_date between p_from and p_to
    group by 1, 2
  )
  select coalesce(sys.bd, rep.bd), coalesce(sys.pm, rep.pm),
         coalesce(sys.rin, 0), coalesce(sys.rout, 0), coalesce(sys.rin, 0) - coalesce(sys.rout, 0),
         coalesce(rep.g, 0), coalesce(rep.r, 0), coalesce(rep.f, 0), coalesce(rep.n, 0),
         case when rep.bd is null then null
              else (coalesce(rep.g, 0) - coalesce(rep.r, 0)) - (coalesce(sys.rin, 0) - coalesce(sys.rout, 0)) end,
         coalesce(rep.c, 0)
  from sys full join rep on sys.bd = rep.bd and sys.pm = rep.pm
  where coalesce(sys.pm, rep.pm) <> 'all' or rep.bd is not null
  order by 1, 2;
end;
$$;

-- =====================================================================
-- 13. Purchases and supplier payments
-- =====================================================================

create or replace function public.supplier_payment_internal(
  p_purchase_id uuid,
  p_amount_halalas integer,
  p_method text,
  p_reference text,
  p_idempotency_key text,
  p_prof public.profiles
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_purchase public.purchases%rowtype;
  v_id uuid;
  v_paid integer;
begin
  select * into v_purchase from public.purchases where id = p_purchase_id for update;
  if v_purchase.id is null then raise exception 'Unknown purchase'; end if;
  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_id from public.supplier_payments where idempotency_key = p_idempotency_key;
    if v_id is not null then return v_id; end if;
  end if;
  if not public.valid_payment_method(coalesce(p_method, '')) or p_method = 'mobile' then
    raise exception 'Unsupported payment method';
  end if;
  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  if p_amount_halalas > v_purchase.total_halalas - v_purchase.paid_halalas then
    raise exception 'Payment is more than the supplier balance (% halalas)', v_purchase.total_halalas - v_purchase.paid_halalas;
  end if;
  insert into public.supplier_payments (supplier_id, purchase_id, amount_halalas, payment_method, reference,
    business_date, idempotency_key, created_by, created_by_name, created_at)
  values (v_purchase.supplier_id, v_purchase.id, p_amount_halalas, p_method, coalesce(p_reference, ''),
    public.business_date_key(), nullif(p_idempotency_key, ''), p_prof.id, p_prof.name, public.now_ms())
  returning id into v_id;
  v_paid := v_purchase.paid_halalas + p_amount_halalas;
  update public.purchases set
    paid_halalas = v_paid,
    payment_status = case when v_paid >= total_halalas then 'paid' else 'partially_paid' end
  where id = v_purchase.id;
  perform public.write_audit('SUPPLIER_PAYMENT_RECORDED', p_prof.name || ' paid supplier for ' || v_purchase.purchase_number,
    p_prof, jsonb_build_object('purchase_number', v_purchase.purchase_number, 'amount', p_amount_halalas));
  return v_id;
end;
$$;

create or replace function public.record_supplier_payment(
  p_purchase_id uuid,
  p_amount_halalas integer,
  p_method text,
  p_reference text default '',
  p_idempotency_key text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  return public.supplier_payment_internal(p_purchase_id, p_amount_halalas, p_method, p_reference,
    p_idempotency_key, public.active_staff());
end;
$$;

-- One call: purchase + lines + stock in + movements + optional payment + audit.
-- A purchase is inventory, not an expense: do not also record it on the Expenses page.
create or replace function public.create_purchase(
  p_supplier_id uuid,
  p_items jsonb,
  p_vat_halalas integer default 0,
  p_invoice_reference text default '',
  p_notes text default '',
  p_paid_halalas integer default 0,
  p_payment_method text default null,
  p_idempotency_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prof public.profiles;
  v_pid uuid;
  v_no text;
  v_item jsonb;
  v_inv public.inventory%rowtype;
  v_qty numeric;
  v_unit integer;
  v_line integer;
  v_subtotal integer := 0;
  v_total integer;
  v_vat integer := coalesce(p_vat_halalas, 0);
  v_nowms bigint := public.now_ms();
  v_next numeric;
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  v_prof := public.active_staff();
  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_pid from public.purchases where idempotency_key = p_idempotency_key;
    if v_pid is not null then return (select to_jsonb(p) from public.purchases p where p.id = v_pid); end if;
  end if;
  perform 1 from public.suppliers where id = p_supplier_id;
  if not found then raise exception 'Choose a supplier'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 then raise exception 'Add at least one item'; end if;
  if v_vat < 0 then raise exception 'VAT cannot be negative'; end if;

  v_no := public.next_order_number('purchases', 'P');
  insert into public.purchases (purchase_number, supplier_id, date_key, subtotal_halalas, vat_halalas, total_halalas,
    payment_status, created_by, created_by_name, created_at, idempotency_key, invoice_reference, notes)
  values (v_no, p_supplier_id, public.business_date_key(v_nowms), 0, v_vat, 0, 'unpaid', v_prof.id, v_prof.name,
    v_nowms, nullif(p_idempotency_key, ''), coalesce(p_invoice_reference, ''), coalesce(p_notes, ''))
  returning id into v_pid;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_qty := (v_item->>'quantity')::numeric;
    v_unit := (v_item->>'unit_cost_halalas')::integer;
    if v_qty is null or v_qty <= 0 or v_qty > 100000 then raise exception 'Invalid quantity'; end if;
    if v_unit is null or v_unit < 0 then raise exception 'Invalid unit cost'; end if;
    select * into v_inv from public.inventory where id = (v_item->>'inventory_id')::uuid for update;
    if v_inv.id is null then raise exception 'Unknown stock item'; end if;
    v_line := round(v_qty * v_unit)::integer;
    v_subtotal := v_subtotal + v_line;
    insert into public.purchase_items (purchase_id, inventory_id, quantity, unit_cost_halalas, total_halalas)
    values (v_pid, v_inv.id, v_qty, v_unit, v_line);
    v_next := v_inv.quantity + v_qty;
    update public.inventory set
      quantity = v_next,
      status = case when v_next <= 0 then 'out' when v_next <= min_stock then 'low' else 'good' end,
      last_updated = v_nowms
    where id = v_inv.id;
    insert into public.stock_movements (inventory_id, item_name, type, quantity, unit, previous_quantity, new_quantity,
      note, created_by, created_by_name, created_at)
    values (v_inv.id, v_inv.name, 'stock_in', v_qty, v_inv.unit, v_inv.quantity, v_next,
      'Purchase ' || v_no, v_prof.id, v_prof.name, v_nowms);
  end loop;

  v_total := v_subtotal + v_vat;
  update public.purchases set subtotal_halalas = v_subtotal, total_halalas = v_total where id = v_pid;
  perform public.write_audit('PURCHASE_CREATED', v_prof.name || ' recorded purchase ' || v_no, v_prof,
    jsonb_build_object('purchase_number', v_no, 'total', v_total, 'lines', jsonb_array_length(p_items)));

  if coalesce(p_paid_halalas, 0) > 0 then
    if p_payment_method is null then raise exception 'Choose a payment method'; end if;
    perform public.supplier_payment_internal(v_pid, p_paid_halalas, p_payment_method, p_invoice_reference,
      case when p_idempotency_key is null then null else p_idempotency_key || ':payment' end, v_prof);
  end if;
  return (select to_jsonb(p) from public.purchases p where p.id = v_pid);
end;
$$;

create or replace function public.supplier_balances()
returns table (supplier_id uuid, supplier_name text, purchases_halalas integer, paid_halalas integer, balance_halalas integer)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  return query
  select s.id, s.name,
         coalesce(sum(p.total_halalas), 0)::integer,
         coalesce(sum(p.paid_halalas), 0)::integer,
         coalesce(sum(p.total_halalas - p.paid_halalas), 0)::integer
  from public.suppliers s
  left join public.purchases p on p.supplier_id = s.id
  group by s.id, s.name
  order by s.name;
end;
$$;

-- =====================================================================
-- 14. Restaurant financial report (from source rows, not the legacy summary)
-- =====================================================================

create or replace function public.restaurant_financial_report(p_from text, p_to text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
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
  if not public.is_owner() then raise exception 'Owner access required'; end if;
  if p_from !~ '^\d{4}-\d{2}-\d{2}$' or p_to !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Invalid date'; end if;

  select jsonb_build_object(
    'orders', count(*),
    'gross_halalas', coalesce(sum(subtotal_halalas), 0),
    'discounts_halalas', coalesce(sum(discount_halalas), 0),
    'net_inc_vat_halalas', coalesce(sum(total_halalas), 0),
    'vat_halalas', coalesce(sum(vat_amount_halalas), 0),
    'net_ex_vat_halalas', coalesce(sum(total_halalas - vat_amount_halalas), 0))
  into v_sales
  from public.orders where date_key between p_from and p_to;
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
  from public.group_orders;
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
  from public.refunds where business_date between p_from and p_to;
  v_refunds := v_refunds || jsonb_build_object(
    'pending_count', (select count(*) from public.refunds where status = 'pending'),
    'pending_halalas', (select coalesce(sum(amount_halalas), 0) from public.refunds where status = 'pending'));
  v_refund_ex := (v_refunds->>'ex_vat_halalas')::integer;

  select coalesce(jsonb_object_agg(pm, amt), '{}'::jsonb) into v_received
  from (select payment_method pm, sum(amount_halalas) amt from public.payments
        where direction = 'in' and status = 'completed' and business_date between p_from and p_to group by 1) s;
  select coalesce(jsonb_object_agg(pm, amt), '{}'::jsonb) into v_paid_out
  from (select payment_method pm, sum(amount_halalas) amt from public.payments
        where direction = 'out' and status = 'completed' and business_date between p_from and p_to group by 1) s;

  select coalesce(sum(amount_halalas), 0) into v_exp from public.expenses where date_key between p_from and p_to;
  select jsonb_build_object('total_halalas', v_exp,
           'by_category', coalesce((select jsonb_object_agg(category, amt) from (
              select category, sum(amount_halalas) amt from public.expenses
              where date_key between p_from and p_to group by 1) c), '{}'::jsonb))
  into v_expenses;

  select jsonb_build_object('count', count(*), 'total_halalas', coalesce(sum(total_halalas), 0),
           'vat_halalas', coalesce(sum(vat_halalas), 0), 'paid_halalas', coalesce(sum(paid_halalas), 0))
  into v_purchases
  from public.purchases where date_key between p_from and p_to;

  select jsonb_build_object(
    'group_balance_due_halalas', coalesce(sum(balance_halalas) filter (where status <> 'cancelled'), 0),
    'customer_deposits_held_halalas', coalesce(sum(paid_halalas - refunded_halalas) filter (
        where status = 'pending' and revenue_recognized_at is null), 0),
    'cancelled_credit_halalas', coalesce(sum(paid_halalas - refunded_halalas) filter (where status = 'cancelled'), 0),
    'supplier_balance_halalas', (select coalesce(sum(total_halalas - paid_halalas), 0) from public.purchases))
  into v_outstanding
  from public.group_orders;

  return jsonb_build_object(
    'from', p_from, 'to', p_to,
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

-- =====================================================================
-- 15. Live updates for the new screens (RLS still decides who receives what)
-- =====================================================================

do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['refunds', 'payments', 'shifts', 'purchases'] loop
      if not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

-- =====================================================================
-- 16. Function privileges: deny by default, explicit allow-list
-- =====================================================================

revoke execute on function public.valid_payment_method(text) from public, anon;
revoke execute on function public.group_payment_status(integer, integer, integer) from public, anon;
revoke execute on function public.guard_shift_change() from public, anon, authenticated;
revoke execute on function public.active_staff() from public, anon, authenticated;
revoke execute on function public.write_audit(text, text, public.profiles, jsonb) from public, anon, authenticated;
revoke execute on function public.refund_capacity(uuid, uuid, text, uuid) from public, anon, authenticated;
revoke execute on function public.settle_refund_internal(uuid, uuid, text, public.profiles) from public, anon, authenticated;
revoke execute on function public.apply_refund_approval(uuid, uuid, public.profiles) from public, anon, authenticated;
revoke execute on function public.request_refund_internal(uuid, uuid, integer, text, text, text, text) from public, anon, authenticated;
revoke execute on function public.group_payment_internal(uuid, integer, text, text, text, public.profiles) from public, anon, authenticated;
revoke execute on function public.supplier_payment_internal(uuid, integer, text, text, text, public.profiles) from public, anon, authenticated;
revoke execute on function public.shift_cash_breakdown(uuid) from public, anon, authenticated;

revoke execute on function public.create_refund(uuid, integer, text, text, text, text) from public, anon;
revoke execute on function public.create_group_refund(uuid, integer, text, text, text, text) from public, anon;
revoke execute on function public.approve_refund(uuid, uuid) from public, anon;
revoke execute on function public.reject_refund(uuid, text) from public, anon;
revoke execute on function public.confirm_refund_settlement(uuid, text) from public, anon;
revoke execute on function public.finalize_sale(jsonb, jsonb, integer, text, text, text) from public, anon;
revoke execute on function public.record_group_payment(uuid, integer, text, text, text) from public, anon;
revoke execute on function public.create_group_order(text, text, text, text, bigint, jsonb, text, text, integer, text, text) from public, anon;
revoke execute on function public.complete_group_order(uuid) from public, anon;
revoke execute on function public.cancel_group_order(uuid, text) from public, anon;
revoke execute on function public.close_shift(integer, text) from public, anon;
revoke execute on function public.review_shift(uuid, text) from public, anon;
revoke execute on function public.record_expense(text, text, integer, text, text, text, uuid) from public, anon;
revoke execute on function public.record_settlement_report(text, text, text, text, integer, integer, integer, integer, text, text, text, text) from public, anon;
revoke execute on function public.electronic_reconciliation(text, text) from public, anon;
revoke execute on function public.record_supplier_payment(uuid, integer, text, text, text) from public, anon;
revoke execute on function public.create_purchase(uuid, jsonb, integer, text, text, integer, text, text) from public, anon;
revoke execute on function public.supplier_balances() from public, anon;
revoke execute on function public.restaurant_financial_report(text, text) from public, anon;

grant execute on function public.valid_payment_method(text) to authenticated;
grant execute on function public.group_payment_status(integer, integer, integer) to authenticated;
grant execute on function public.create_refund(uuid, integer, text, text, text, text) to authenticated;
grant execute on function public.create_group_refund(uuid, integer, text, text, text, text) to authenticated;
grant execute on function public.approve_refund(uuid, uuid) to authenticated;
grant execute on function public.reject_refund(uuid, text) to authenticated;
grant execute on function public.confirm_refund_settlement(uuid, text) to authenticated;
grant execute on function public.finalize_sale(jsonb, jsonb, integer, text, text, text) to authenticated;
grant execute on function public.record_group_payment(uuid, integer, text, text, text) to authenticated;
grant execute on function public.create_group_order(text, text, text, text, bigint, jsonb, text, text, integer, text, text) to authenticated;
grant execute on function public.complete_group_order(uuid) to authenticated;
grant execute on function public.cancel_group_order(uuid, text) to authenticated;
grant execute on function public.close_shift(integer, text) to authenticated;
grant execute on function public.review_shift(uuid, text) to authenticated;
grant execute on function public.record_expense(text, text, integer, text, text, text, uuid) to authenticated;
grant execute on function public.record_settlement_report(text, text, text, text, integer, integer, integer, integer, text, text, text, text) to authenticated;
grant execute on function public.electronic_reconciliation(text, text) to authenticated;
grant execute on function public.record_supplier_payment(uuid, integer, text, text, text) to authenticated;
grant execute on function public.create_purchase(uuid, jsonb, integer, text, text, integer, text, text) to authenticated;
grant execute on function public.supplier_balances() to authenticated;
grant execute on function public.restaurant_financial_report(text, text) to authenticated;

grant execute on all functions in schema public to service_role;
