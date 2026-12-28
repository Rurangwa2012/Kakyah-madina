-- Phase 3B (2 of 3): posting rules wired to restaurant events, security deposits, cash transfers,
-- daily market expenses (limits, evidence, approval), bank deposits.
-- Additive only. Existing functions keep their behaviour; the ledger listens through triggers that
-- write a posting event in the same transaction (posted at commit, never blocking the sale).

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

-- ============================================================================ new operational columns and tables
-- Genuine refundable security deposits (not part of the price, no VAT) are separate from advances.
alter table public.payments drop constraint payments_kind_check;
alter table public.payments add constraint payments_kind_check
  check (kind in ('sale', 'group_deposit', 'group_payment', 'refund', 'security_deposit'));
alter table public.group_orders add column if not exists security_deposit_held_halalas integer not null default 0
  check (security_deposit_held_halalas >= 0);

-- Where drawer cash goes to / comes from. Transfers are never revenue or expense.
alter table public.cash_movements add column if not exists transfer_account text not null default 'safe'
  check (transfer_account in ('safe', 'bank', 'owner_capital', 'owner_drawings'));

-- Daily market expenses: approval after the fact, evidence, VAT only with a tax invoice.
alter table public.expenses
  add column if not exists approval_status text not null default 'legacy'
    check (approval_status in ('legacy', 'pending', 'approved', 'rejected')),
  add column if not exists approved_by uuid references auth.users(id),
  add column if not exists approved_at timestamptz,
  add column if not exists decision_note text,
  add column if not exists vat_halalas integer not null default 0 check (vat_halalas >= 0),
  add column if not exists tax_invoice_ref text not null default '' check (length(tax_invoice_ref) <= 120),
  add column if not exists supplier_name text not null default '' check (length(supplier_name) <= 160),
  add column if not exists evidence_path text check (length(evidence_path) <= 300);
alter table public.expenses alter column approval_status set default 'pending';
alter table public.expenses add constraint expenses_vat_within_amount check (vat_halalas <= amount_halalas) not valid;

create table public.finance_settings (
  business_id uuid primary key references public.businesses(id),
  drawer_expense_limit_halalas integer check (drawer_expense_limit_halalas > 0),
  evidence_required_above_halalas integer check (evidence_required_above_halalas >= 0),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);
comment on column public.finance_settings.drawer_expense_limit_halalas is
  'Largest single expense paid from a drawer. Null = no limit configured (every drawer expense still needs approval).';
comment on column public.finance_settings.evidence_required_above_halalas is
  'Approval needs attached evidence above this amount. Null = evidence always required.';

create table public.bank_deposits (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null default public.restaurant_business_id() references public.businesses(id),
  deposit_date date not null,
  amount_halalas integer not null check (amount_halalas > 0),
  reference text not null default '' check (length(reference) <= 120),
  idempotency_key text unique check (length(idempotency_key) between 8 and 200),
  recorded_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- ============================================================================ helpers for the rules
create or replace function public.ledger_method_key(p_method text, p_from_shift boolean default true)
returns text language sql immutable as $$
  select case
    when p_method = 'cash' then case when p_from_shift then 'cash.drawer' else 'cash.safe' end
    when p_method = 'mada' then 'clearing.mada'
    when p_method in ('visa', 'card') then 'clearing.card'
    when p_method in ('apple_pay', 'mobile') then 'clearing.mobile'
    when p_method = 'bank_transfer' then 'clearing.transfer'
    else 'clearing.other' end;
$$;

-- Account used for money paid out that is not drawer cash (expenses, suppliers).
create or replace function public.ledger_paid_from_key(p_method text)
returns text language plpgsql immutable as $$
begin
  if p_method = 'cash' then return 'cash.safe'; end if;
  if p_method in ('bank_transfer', 'mada', 'visa', 'card', 'apple_pay') then return 'bank.main'; end if;
  raise exception 'Choose how this was paid (cash or bank) before it can be posted' using errcode = 'KY001';
end $$;

-- Balance (credit minus debit) of a mapped account for one subledger item.
create or replace function public.ledger_sub_balance(p_business uuid, p_key text, p_type text, p_id uuid,
  p_tax_codes text[] default null)
returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(l.credit_halalas - l.debit_halalas), 0)
  from public.journal_lines l
  join public.businesses b on b.id = p_business
  where l.legal_entity_id = b.legal_entity_id
    and l.account_id = public.ledger_account_for(b.legal_entity_id, p_business, p_key)
    and l.subledger_type = p_type and l.subledger_id = p_id
    and (p_tax_codes is null or l.tax_code = any(p_tax_codes));
$$;

-- Events of one group order must post in order (advance VAT depends on what is already posted).
create or replace function public.ledger_require_prior(p_event public.posting_events, p_group uuid)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if exists (
    select 1 from public.posting_events e
    where e.id < p_event.id and e.status in ('pending', 'failed', 'blocked')
      and ((e.source_type = 'group_order' and e.source_id = p_group)
        or (e.source_type = 'payment' and e.source_id in (select id from public.payments where group_order_id = p_group))
        or (e.source_type = 'refund' and e.source_id in (select id from public.refunds where group_order_id = p_group)))
  ) then
    raise exception 'Waiting for an earlier event of the same group order' using errcode = 'KY001';
  end if;
end $$;

create or replace function public.ledger_line(p_key text, p_debit bigint, p_credit bigint,
  p_sub_type text default null, p_sub_id uuid default null, p_tax text default null, p_base bigint default null,
  p_memo text default '')
returns jsonb language sql immutable as $$
  select jsonb_strip_nulls(jsonb_build_object('key', p_key, 'debit', p_debit, 'credit', p_credit,
    'subledger_type', p_sub_type, 'subledger_id', p_sub_id, 'tax_code', p_tax, 'vat_base', p_base, 'memo', p_memo));
$$;

-- ============================================================================ the rules
create or replace function public.ledger_build_event(p_event public.posting_events)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_lines jsonb := '[]';
  v_date date;
  v_branch uuid;
  v_desc text;
  o public.orders;
  p public.payments;
  g public.group_orders;
  r public.refunds;
  s public.shifts;
  cm public.cash_movements;
  e public.expenses;
  pu public.purchases;
  sp public.supplier_payments;
  sr public.settlement_reports;
  bd public.bank_deposits;
  v_paid bigint;
  v_total bigint;
  v_vat bigint;
  v_adv_net bigint;
  v_adv_vat bigint;
  v_adv_gross bigint;
  v_ar bigint;
  v_key text;
  v_net bigint;
  v_settled bigint;
  v_completion uuid;
begin
  case p_event.source_type
  -- ---------------------------------------------------------------- counter sale
  when 'order' then
    select * into o from public.orders where id = p_event.source_id;
    if o.id is null then raise exception 'Order not found'; end if;
    select coalesce(sum(amount_halalas), 0) into v_paid from public.payments
    where order_id = o.id and kind = 'sale' and direction = 'in' and status = 'completed';
    if v_paid = 0 and o.total_halalas > 0 then
      raise exception 'Sale has no payment records' using errcode = 'KY001';
    end if;
    if v_paid <> o.total_halalas then raise exception 'Sale payments do not equal the order total'; end if;
    v_vat := coalesce(o.vat_amount_halalas, 0);
    select coalesce(jsonb_agg(public.ledger_line(public.ledger_method_key(payment_method), sum_amount, 0, 'order', o.id,
             null, null, payment_method)), '[]')
      into v_lines
    from (select payment_method, sum(amount_halalas)::bigint sum_amount from public.payments
          where order_id = o.id and kind = 'sale' and direction = 'in' and status = 'completed'
          group by payment_method) x;
    v_lines := v_lines
      || public.ledger_line('sales.pos', 0, o.total_halalas - v_vat, 'order', o.id)
      || public.ledger_line('vat.output', 0, v_vat, 'order', o.id, 'sale', o.total_halalas - v_vat);
    v_date := o.date_key::date; v_branch := o.branch_id; v_desc := 'Sale ' || o.order_number;

  -- ---------------------------------------------------------------- payments (group orders, refunds paid, security deposits)
  when 'payment' then
    select * into p from public.payments where id = p_event.source_id;
    if p.id is null then raise exception 'Payment not found'; end if;
    v_date := p.business_date::date; v_branch := p.branch_id;
    if p.kind in ('group_deposit', 'group_payment') then
      select * into g from public.group_orders where id = p.group_order_id;
      perform public.ledger_require_prior(p_event, g.id);
      if g.revenue_recognized_at is not null and g.revenue_recognized_at <= p.created_at then
        -- Paid after completion: settles the receivable, no new revenue or VAT.
        v_lines := jsonb_build_array(
          public.ledger_line(public.ledger_method_key(p.payment_method), p.amount_halalas, 0, 'group_order', g.id, null, null, p.payment_method),
          public.ledger_line('ar.customers', 0, p.amount_halalas, 'group_order', g.id));
        v_desc := 'Payment received for ' || g.order_number;
      else
        -- Advance before completion: VAT at the tax point (receipt), never again at completion.
        v_total := g.total_halalas;
        v_vat := coalesce(g.vat_amount_halalas, 0);
        v_adv_net := public.ledger_sub_balance(g.business_id, 'deposits.customers', 'group_order', g.id);
        v_adv_vat := public.ledger_sub_balance(g.business_id, 'vat.output', 'group_order', g.id, array['advance', 'advance_refund']);
        v_adv_gross := v_adv_net + v_adv_vat;
        if v_total <= 0 or v_vat = 0 then
          v_vat := 0;
        elsif v_adv_gross + p.amount_halalas >= v_total then
          v_vat := v_vat - v_adv_vat;                       -- last advance takes the rounding remainder
        else
          v_vat := round(p.amount_halalas::numeric * v_vat / v_total)::bigint;
        end if;
        if v_vat < 0 or v_vat > p.amount_halalas then raise exception 'Advance VAT out of range'; end if;
        v_lines := jsonb_build_array(
          public.ledger_line(public.ledger_method_key(p.payment_method), p.amount_halalas, 0, 'group_order', g.id, null, null, p.payment_method),
          public.ledger_line('deposits.customers', 0, p.amount_halalas - v_vat, 'group_order', g.id),
          public.ledger_line('vat.output', 0, v_vat, 'group_order', g.id, 'advance', p.amount_halalas - v_vat));
        v_desc := 'Advance received for ' || g.order_number;
      end if;
    elsif p.kind = 'refund' and p.direction = 'out' then
      select * into r from public.refunds where id = p.refund_id;
      v_lines := jsonb_build_array(
        public.ledger_line('refunds.payable', p.amount_halalas, 0,
          case when r.group_order_id is not null then 'group_order' else 'order' end,
          coalesce(r.group_order_id, r.original_order_id)),
        public.ledger_line(public.ledger_method_key(p.payment_method), 0, p.amount_halalas, null, null, null, null, p.payment_method));
      v_desc := 'Refund paid ' || coalesce(r.refund_number, '');
    elsif p.kind = 'security_deposit' then
      select * into g from public.group_orders where id = p.group_order_id;
      if p.direction = 'in' then
        v_lines := jsonb_build_array(
          public.ledger_line(public.ledger_method_key(p.payment_method), p.amount_halalas, 0, 'group_order', g.id, null, null, p.payment_method),
          public.ledger_line('deposits.security', 0, p.amount_halalas, 'group_order', g.id));
        v_desc := 'Security deposit held for ' || g.order_number;
      else
        v_lines := jsonb_build_array(
          public.ledger_line('deposits.security', p.amount_halalas, 0, 'group_order', g.id),
          public.ledger_line(public.ledger_method_key(p.payment_method), 0, p.amount_halalas, 'group_order', g.id, null, null, p.payment_method));
        v_desc := 'Security deposit returned for ' || g.order_number;
      end if;
    else
      raise exception 'Nothing to post for this payment kind' using errcode = 'KY002';
    end if;

  -- ---------------------------------------------------------------- group order completion / legacy reversal
  when 'group_order' then
    select * into g from public.group_orders where id = p_event.source_id;
    perform public.ledger_require_prior(p_event, g.id);
    v_branch := g.branch_id;
    if p_event.source_event = 'completed' then
      v_total := g.total_halalas;
      v_vat := coalesce(g.vat_amount_halalas, 0);
      v_adv_net := public.ledger_sub_balance(g.business_id, 'deposits.customers', 'group_order', g.id);
      v_adv_vat := public.ledger_sub_balance(g.business_id, 'vat.output', 'group_order', g.id, array['advance', 'advance_refund']);
      v_ar := v_total - v_adv_net - v_adv_vat;
      if v_ar < 0 then raise exception 'Advances held exceed the order total'; end if;
      if v_vat - v_adv_vat < 0 then raise exception 'VAT already declared on advances exceeds the order VAT'; end if;
      v_lines := jsonb_build_array(
        public.ledger_line('deposits.customers', v_adv_net, 0, 'group_order', g.id),
        public.ledger_line('ar.customers', v_ar, 0, 'group_order', g.id),
        public.ledger_line('sales.group', 0, v_total - v_vat, 'group_order', g.id),
        public.ledger_line('vat.output', 0, v_vat - v_adv_vat, 'group_order', g.id, 'sale', (v_total - v_vat) - v_adv_net));
      v_date := g.revenue_date::date; v_desc := 'Group order completed ' || g.order_number;
    else
      select id into v_completion from public.journal_entries
      where source_type = 'group_order' and source_id = g.id and source_event = 'completed';
      if v_completion is null then raise exception 'No completion entry to reverse' using errcode = 'KY002'; end if;
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account_id', account_id, 'debit', credit_halalas,
               'credit', debit_halalas, 'subledger_type', subledger_type, 'subledger_id', subledger_id,
               'tax_code', tax_code, 'vat_base', -vat_base_halalas)) order by line_no)
        into v_lines from public.journal_lines where entry_id = v_completion;
      v_date := public.business_date_key(g.revenue_reversed_at)::date;
      v_desc := 'Group order cancelled after revenue ' || g.order_number;
    end if;

  -- ---------------------------------------------------------------- refunds (approval day)
  when 'refund' then
    select * into r from public.refunds where id = p_event.source_id;
    v_date := r.business_date::date; v_branch := r.branch_id;
    if r.original_order_id is not null then
      select * into o from public.orders where id = r.original_order_id;
      if (select coalesce(sum(amount_halalas), 0) from public.refunds where original_order_id = o.id and status = 'approved') > o.total_halalas
         or (select coalesce(sum(vat_amount_halalas), 0) from public.refunds where original_order_id = o.id and status = 'approved')
            > coalesce(o.vat_amount_halalas, 0) then
        raise exception 'Refunds exceed the original sale or its VAT';
      end if;
      v_lines := jsonb_build_array(
        public.ledger_line('sales.returns', r.ex_vat_halalas, 0, 'order', o.id),
        public.ledger_line('vat.output', r.vat_amount_halalas, 0, 'order', o.id, 'refund', r.ex_vat_halalas),
        public.ledger_line('refunds.payable', 0, r.amount_halalas, 'order', o.id));
      v_desc := 'Refund approved ' || r.refund_number || ' for ' || o.order_number;
    else
      select * into g from public.group_orders where id = r.group_order_id;
      perform public.ledger_require_prior(p_event, g.id);
      if r.revenue_reversal then
        if (select coalesce(sum(amount_halalas), 0) from public.refunds where group_order_id = g.id and status = 'approved' and revenue_reversal) > g.total_halalas
           or (select coalesce(sum(vat_amount_halalas), 0) from public.refunds where group_order_id = g.id and status = 'approved' and revenue_reversal)
              > coalesce(g.vat_amount_halalas, 0) then
          raise exception 'Refunds exceed the original sale or its VAT';
        end if;
        v_lines := jsonb_build_array(
          public.ledger_line('sales.returns', r.ex_vat_halalas, 0, 'group_order', g.id),
          public.ledger_line('vat.output', r.vat_amount_halalas, 0, 'group_order', g.id, 'refund', r.ex_vat_halalas),
          public.ledger_line('refunds.payable', 0, r.amount_halalas, 'group_order', g.id));
      else
        -- Advance returned before completion: reverse the advance and its VAT proportionally.
        v_adv_net := public.ledger_sub_balance(g.business_id, 'deposits.customers', 'group_order', g.id);
        v_adv_vat := public.ledger_sub_balance(g.business_id, 'vat.output', 'group_order', g.id, array['advance', 'advance_refund']);
        v_adv_gross := v_adv_net + v_adv_vat;
        if r.amount_halalas > v_adv_gross then
          raise exception 'Refund exceeds the advance held in the ledger for this order (opening advances must be entered per order)';
        end if;
        v_vat := case when r.amount_halalas = v_adv_gross then v_adv_vat
                      when v_adv_gross = 0 then 0
                      else round(r.amount_halalas::numeric * v_adv_vat / v_adv_gross)::bigint end;
        v_lines := jsonb_build_array(
          public.ledger_line('deposits.customers', r.amount_halalas - v_vat, 0, 'group_order', g.id),
          public.ledger_line('vat.output', v_vat, 0, 'group_order', g.id, 'advance_refund', r.amount_halalas - v_vat),
          public.ledger_line('refunds.payable', 0, r.amount_halalas, 'group_order', g.id));
      end if;
      v_desc := 'Refund approved ' || r.refund_number || ' for ' || g.order_number;
    end if;

  -- ---------------------------------------------------------------- shifts
  when 'shift' then
    select * into s from public.shifts where id = p_event.source_id;
    v_branch := s.branch_id;
    if p_event.source_event = 'opened' then
      v_lines := jsonb_build_array(
        public.ledger_line('cash.drawer', s.opening_cash_halalas, 0, 'shift', s.id),
        public.ledger_line('cash.safe', 0, s.opening_cash_halalas, 'shift', s.id, null, null, 'Opening float'));
      v_date := public.business_date_key(s.opened_at)::date; v_desc := 'Shift opened — float from the safe';
    else
      v_lines := jsonb_build_array(
        public.ledger_line('cash.short', greatest(-coalesce(s.cash_difference_halalas, 0), 0), 0, 'shift', s.id),
        public.ledger_line('cash.drawer', 0, greatest(-coalesce(s.cash_difference_halalas, 0), 0), 'shift', s.id),
        public.ledger_line('cash.drawer', greatest(coalesce(s.cash_difference_halalas, 0), 0), 0, 'shift', s.id),
        public.ledger_line('cash.over', 0, greatest(coalesce(s.cash_difference_halalas, 0), 0), 'shift', s.id),
        public.ledger_line('cash.safe', coalesce(s.actual_cash_halalas, 0), 0, 'shift', s.id, null, null, 'Counted cash to the safe'),
        public.ledger_line('cash.drawer', 0, coalesce(s.actual_cash_halalas, 0), 'shift', s.id));
      v_date := public.business_date_key(s.closed_at)::date; v_desc := 'Shift closed — counted cash to the safe';
    end if;

  -- ---------------------------------------------------------------- drawer transfers (never revenue or expense)
  when 'cash_movement' then
    select * into cm from public.cash_movements where id = p_event.source_id;
    v_key := case cm.transfer_account when 'bank' then 'bank.main' when 'owner_capital' then 'equity.capital'
                                     when 'owner_drawings' then 'equity.drawings' else 'cash.safe' end;
    if cm.type = 'cash_in' then
      v_lines := jsonb_build_array(public.ledger_line('cash.drawer', cm.amount_halalas, 0, 'shift', cm.shift_id, null, null, cm.reason),
                                   public.ledger_line(v_key, 0, cm.amount_halalas));
    else
      v_lines := jsonb_build_array(public.ledger_line(v_key, cm.amount_halalas, 0, null, null, null, null, cm.reason),
                                   public.ledger_line('cash.drawer', 0, cm.amount_halalas, 'shift', cm.shift_id));
    end if;
    v_date := public.business_date_key(cm.created_at)::date; v_branch := cm.branch_id;
    v_desc := 'Cash ' || replace(cm.type, '_', ' ') || ' (' || cm.transfer_account || ')';

  -- ---------------------------------------------------------------- expenses
  when 'expense' then
    select * into e from public.expenses where id = p_event.source_id;
    v_branch := e.branch_id;
    v_vat := case when e.vat_halalas > 0 and length(trim(e.tax_invoice_ref)) > 0 then e.vat_halalas else 0 end;
    v_key := 'expense.' || e.category;
    if p_event.source_event in ('recorded', 'approved') then
      v_lines := jsonb_build_array(
        public.ledger_line(v_key, e.amount_halalas - v_vat, 0, 'expense', e.id, null, null, left(e.description, 200)),
        public.ledger_line('vat.input', v_vat, 0, 'expense', e.id, 'expense', e.amount_halalas - v_vat),
        public.ledger_line(case when e.shift_id is not null then 'cash.drawer' else public.ledger_paid_from_key(e.payment_method) end,
          0, e.amount_halalas, case when e.shift_id is not null then 'shift' end, e.shift_id));
      v_date := e.date_key::date; v_desc := 'Expense: ' || left(e.description, 200);
    else
      -- Rejected after the money left: reclassify to "expenses under review" (never deleted).
      if not exists (select 1 from public.journal_entries where source_type = 'expense' and source_id = e.id) then
        raise exception 'Nothing was posted for this expense' using errcode = 'KY002';
      end if;
      v_lines := jsonb_build_array(
        public.ledger_line('expenses.review', e.amount_halalas - v_vat, 0, 'expense', e.id),
        public.ledger_line(v_key, 0, e.amount_halalas - v_vat, 'expense', e.id));
      v_date := public.riyadh_today(); v_desc := 'Expense rejected — under review: ' || left(e.description, 200);
    end if;

  -- ---------------------------------------------------------------- purchases and suppliers
  when 'purchase' then
    select * into pu from public.purchases where id = p_event.source_id;
    v_vat := case when pu.vat_halalas > 0 and length(trim(coalesce(pu.invoice_reference, ''))) > 0 then pu.vat_halalas else 0 end;
    v_lines := jsonb_build_array(
      public.ledger_line('inventory.food', pu.total_halalas - v_vat, 0, 'supplier', pu.supplier_id, null, null, pu.purchase_number),
      public.ledger_line('vat.input', v_vat, 0, 'supplier', pu.supplier_id, 'purchase', pu.total_halalas - v_vat),
      public.ledger_line('ap.suppliers', 0, pu.total_halalas, 'supplier', pu.supplier_id));
    v_date := pu.date_key::date; v_desc := 'Purchase ' || pu.purchase_number;
  when 'supplier_payment' then
    select * into sp from public.supplier_payments where id = p_event.source_id;
    v_lines := jsonb_build_array(
      public.ledger_line('ap.suppliers', sp.amount_halalas, 0, 'supplier', sp.supplier_id),
      public.ledger_line(public.ledger_paid_from_key(sp.payment_method), 0, sp.amount_halalas, null, null, null, null, sp.reference));
    v_date := sp.business_date::date; v_desc := 'Supplier payment';

  -- ---------------------------------------------------------------- electronic settlements (Hala, mada, Visa)
  when 'settlement' then
    select * into sr from public.settlement_reports where id = p_event.source_id;
    if sr.payment_method = 'all' then
      raise exception 'Record the settlement per payment method (mada, Visa, ...) so it can be posted' using errcode = 'KY001';
    end if;
    v_settled := sr.reported_gross_halalas - sr.reported_refunds_halalas;
    if sr.reported_net_halalas + sr.fees_halalas <> v_settled then
      raise exception 'Settlement figures do not add up (gross − refunds − fees ≠ net)';
    end if;
    v_lines := jsonb_build_array(
      public.ledger_line('bank.main', sr.reported_net_halalas, 0, null, null, null, null, sr.reference),
      public.ledger_line('fees.card', sr.fees_halalas, 0),
      public.ledger_line(public.ledger_method_key(sr.payment_method), 0, v_settled, null, null, null, null, sr.terminal_id));
    v_date := coalesce(nullif(sr.settlement_date, ''), sr.business_date)::date; v_branch := sr.branch_id;
    v_desc := 'Settlement ' || sr.payment_method || ' ' || sr.terminal_id || ' for ' || sr.business_date;

  -- ---------------------------------------------------------------- safe to bank
  when 'bank_deposit' then
    select * into bd from public.bank_deposits where id = p_event.source_id;
    v_lines := jsonb_build_array(public.ledger_line('bank.main', bd.amount_halalas, 0, null, null, null, null, bd.reference),
                                 public.ledger_line('cash.safe', 0, bd.amount_halalas));
    v_date := bd.deposit_date; v_desc := 'Cash deposited to the bank';
  else
    raise exception 'No posting rule for %', p_event.source_type using errcode = 'KY001';
  end case;

  return jsonb_build_object('date', v_date, 'branch_id', v_branch, 'description', v_desc, 'lines', v_lines);
end $$;

-- ============================================================================ source triggers (same transaction)
create or replace function public.ledger_capture()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  case tg_table_name
  when 'orders' then
    perform public.ledger_enqueue(new.business_id, 'order', new.id, 'sale', new.date_key::date);
  when 'payments' then
    if new.kind in ('group_deposit', 'group_payment', 'refund', 'security_deposit') then
      perform public.ledger_enqueue(new.business_id, 'payment', new.id, new.kind || '_' || new.direction, new.business_date::date);
    end if;
  when 'refunds' then
    if new.status = 'approved' and old.status is distinct from 'approved' then
      perform public.ledger_enqueue(new.business_id, 'refund', new.id, 'approved', new.business_date::date);
    end if;
  when 'group_orders' then
    if new.revenue_recognized_at is not null and old.revenue_recognized_at is null then
      perform public.ledger_enqueue(new.business_id, 'group_order', new.id, 'completed', new.revenue_date::date);
    end if;
    if new.revenue_reversed_at is not null and old.revenue_reversed_at is null then
      perform public.ledger_enqueue(new.business_id, 'group_order', new.id, 'revenue_reversed',
        public.business_date_key(new.revenue_reversed_at)::date);
    end if;
  when 'shifts' then
    if tg_op = 'INSERT' then
      perform public.ledger_enqueue(new.business_id, 'shift', new.id, 'opened', public.business_date_key(new.opened_at)::date);
    elsif new.status = 'closed' and old.status = 'open' then
      perform public.ledger_enqueue(new.business_id, 'shift', new.id, 'closed', public.business_date_key(new.closed_at)::date);
    end if;
  when 'cash_movements' then
    perform public.ledger_enqueue(new.business_id, 'cash_movement', new.id, 'movement', public.business_date_key(new.created_at)::date);
  when 'expenses' then
    if tg_op = 'INSERT' then
      if new.shift_id is not null then
        perform public.ledger_enqueue(new.business_id, 'expense', new.id, 'recorded', new.date_key::date);
      end if;
    elsif new.approval_status is distinct from old.approval_status then
      if new.approval_status = 'approved' and new.shift_id is null then
        perform public.ledger_enqueue(new.business_id, 'expense', new.id, 'approved', new.date_key::date);
      elsif new.approval_status = 'rejected' then
        perform public.ledger_enqueue(new.business_id, 'expense', new.id, 'rejected', public.riyadh_today());
      end if;
    end if;
  when 'purchases' then
    perform public.ledger_enqueue(new.business_id, 'purchase', new.id, 'created', new.date_key::date);
  when 'supplier_payments' then
    perform public.ledger_enqueue(new.business_id, 'supplier_payment', new.id, 'paid', new.business_date::date);
  when 'settlement_reports' then
    perform public.ledger_enqueue(new.business_id, 'settlement', new.id, 'recorded',
      coalesce(nullif(new.settlement_date, ''), new.business_date)::date);
  when 'bank_deposits' then
    perform public.ledger_enqueue(new.business_id, 'bank_deposit', new.id, 'recorded', new.deposit_date);
  end case;
  return null;
end $$;

create trigger orders_ledger after insert on public.orders for each row execute function public.ledger_capture();
create trigger payments_ledger after insert on public.payments for each row execute function public.ledger_capture();
create trigger refunds_ledger after update of status on public.refunds for each row execute function public.ledger_capture();
create trigger group_orders_ledger after update of revenue_recognized_at, revenue_reversed_at on public.group_orders
  for each row execute function public.ledger_capture();
create trigger shifts_ledger_open after insert on public.shifts for each row execute function public.ledger_capture();
create trigger shifts_ledger_close after update of status on public.shifts for each row execute function public.ledger_capture();
create trigger cash_movements_ledger after insert on public.cash_movements for each row execute function public.ledger_capture();
create trigger expenses_ledger after insert or update of approval_status on public.expenses
  for each row execute function public.ledger_capture();
create trigger purchases_ledger after insert on public.purchases for each row execute function public.ledger_capture();
create trigger supplier_payments_ledger after insert on public.supplier_payments for each row execute function public.ledger_capture();
create trigger settlement_reports_ledger after insert on public.settlement_reports for each row execute function public.ledger_capture();
create trigger bank_deposits_ledger after insert on public.bank_deposits for each row execute function public.ledger_capture();

-- Queue past records (historical migration dry runs / backfill from the cutoff). Idempotent.
create or replace function public.ledger_enqueue_history(p_business uuid, p_from date)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_before integer;
  v_after integer;
begin
  if not (public.has_permission(p_business, 'finance.journal.post') and public.has_permission(p_business, 'finance.period.close')) then
    raise exception 'Journal posting and period closing permissions are both required';
  end if;
  select count(*) into v_before from public.posting_events where business_id = p_business;
  perform public.ledger_enqueue(business_id, 'shift', id, 'opened', public.business_date_key(opened_at)::date)
    from public.shifts where business_id = p_business and public.business_date_key(opened_at)::date >= p_from;
  perform public.ledger_enqueue(business_id, 'order', id, 'sale', date_key::date)
    from public.orders where business_id = p_business and date_key::date >= p_from;
  perform public.ledger_enqueue(business_id, 'payment', id, kind || '_' || direction, business_date::date)
    from public.payments where business_id = p_business and kind <> 'sale' and business_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'group_order', id, 'completed', revenue_date::date)
    from public.group_orders where business_id = p_business and revenue_recognized_at is not null and revenue_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'refund', id, 'approved', business_date::date)
    from public.refunds where business_id = p_business and status = 'approved' and business_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'cash_movement', id, 'movement', public.business_date_key(created_at)::date)
    from public.cash_movements where business_id = p_business and public.business_date_key(created_at)::date >= p_from;
  perform public.ledger_enqueue(business_id, 'expense', id, 'recorded', date_key::date)
    from public.expenses where business_id = p_business and shift_id is not null and date_key::date >= p_from;
  perform public.ledger_enqueue(business_id, 'purchase', id, 'created', date_key::date)
    from public.purchases where business_id = p_business and date_key::date >= p_from;
  perform public.ledger_enqueue(business_id, 'supplier_payment', id, 'paid', business_date::date)
    from public.supplier_payments where business_id = p_business and business_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'settlement', id, 'recorded', coalesce(nullif(settlement_date, ''), business_date)::date)
    from public.settlement_reports where business_id = p_business and business_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'shift', id, 'closed', public.business_date_key(closed_at)::date)
    from public.shifts where business_id = p_business and status in ('closed', 'reviewed')
      and public.business_date_key(closed_at)::date >= p_from;
  select count(*) into v_after from public.posting_events where business_id = p_business;
  perform public.write_group_audit('LEDGER_HISTORY_QUEUED', 'Historical records queued for posting', p_business,
    jsonb_build_object('from', p_from, 'queued', v_after - v_before));
  return v_after - v_before;
end $$;

-- ============================================================================ security deposits (refundable, not revenue)
create or replace function public.record_security_deposit(p_group_order_id uuid, p_amount_halalas integer,
  p_method text, p_reference text, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_prof public.profiles := public.active_staff();
  v_group public.group_orders;
  v_sid uuid;
  v_pid uuid;
  v_now bigint := public.now_ms();
begin
  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_pid from public.payments where idempotency_key = p_idempotency_key;
    if v_pid is not null then return v_pid; end if;
  end if;
  select * into v_group from public.group_orders where id = p_group_order_id for update;
  if v_group.id is null then raise exception 'Unknown order'; end if;
  if v_group.status = 'cancelled' then raise exception 'Order is cancelled'; end if;
  if not public.valid_payment_method(coalesce(p_method, '')) or p_method = 'mobile' then raise exception 'Unsupported payment method'; end if;
  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  v_sid := public.current_open_shift(v_prof.id);
  if p_method = 'cash' and v_sid is null then raise exception 'Open a shift before taking cash'; end if;
  insert into public.payments (group_order_id, amount_halalas, payment_method, provider, transaction_reference, status,
    terminal_id, cashier_id, created_at, direction, kind, shift_id, business_date, idempotency_key, recorded_by_name)
  values (v_group.id, p_amount_halalas, p_method, '', coalesce(p_reference, ''), 'completed',
    coalesce((select terminal_id from public.shifts where id = v_sid), 'POS-01'), v_prof.id, v_now, 'in',
    'security_deposit', v_sid, public.business_date_key(v_now), nullif(p_idempotency_key, ''), v_prof.name)
  returning id into v_pid;
  update public.group_orders set security_deposit_held_halalas = security_deposit_held_halalas + p_amount_halalas,
    updated_at = v_now where id = v_group.id;
  perform public.write_audit('SECURITY_DEPOSIT_RECEIVED', v_prof.name || ' took a refundable security deposit on ' || v_group.order_number,
    v_prof, jsonb_build_object('order_number', v_group.order_number, 'amount', p_amount_halalas, 'method', p_method));
  return v_pid;
end $$;

create or replace function public.return_security_deposit(p_group_order_id uuid, p_amount_halalas integer,
  p_method text, p_reason text, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_prof public.profiles := public.active_staff();
  v_group public.group_orders;
  v_sid uuid;
  v_pid uuid;
  v_now bigint := public.now_ms();
begin
  if not public.restaurant_can('restaurant.refund.approve') then raise exception 'Refund approval permission required'; end if;
  if p_idempotency_key is not null and length(p_idempotency_key) >= 8 then
    select id into v_pid from public.payments where idempotency_key = p_idempotency_key;
    if v_pid is not null then return v_pid; end if;
  end if;
  if length(trim(coalesce(p_reason, ''))) = 0 then raise exception 'A reason is required'; end if;
  select * into v_group from public.group_orders where id = p_group_order_id for update;
  if v_group.id is null then raise exception 'Unknown order'; end if;
  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  if p_amount_halalas > v_group.security_deposit_held_halalas then
    raise exception 'More than the security deposit held (% halalas)', v_group.security_deposit_held_halalas;
  end if;
  if not public.valid_payment_method(coalesce(p_method, '')) or p_method = 'mobile' then raise exception 'Unsupported payment method'; end if;
  v_sid := public.current_open_shift(v_prof.id);
  if p_method = 'cash' and v_sid is null then raise exception 'Open a shift before paying cash'; end if;
  insert into public.payments (group_order_id, amount_halalas, payment_method, provider, transaction_reference, status,
    terminal_id, cashier_id, created_at, direction, kind, shift_id, business_date, idempotency_key, recorded_by_name)
  values (v_group.id, p_amount_halalas, p_method, '', trim(p_reason), 'completed',
    coalesce((select terminal_id from public.shifts where id = v_sid), 'POS-01'), v_prof.id, v_now, 'out',
    'security_deposit', v_sid, public.business_date_key(v_now), nullif(p_idempotency_key, ''), v_prof.name)
  returning id into v_pid;
  update public.group_orders set security_deposit_held_halalas = security_deposit_held_halalas - p_amount_halalas,
    updated_at = v_now where id = v_group.id;
  perform public.write_audit('SECURITY_DEPOSIT_RETURNED', v_prof.name || ' returned a security deposit on ' || v_group.order_number,
    v_prof, jsonb_build_object('order_number', v_group.order_number, 'amount', p_amount_halalas, 'reason', trim(p_reason)));
  return v_pid;
end $$;

-- Cash security deposits taken into a drawer count in the shift's expected cash.
select pg_temp.patch_function('public.shift_cash_breakdown(uuid)'::regprocedure,
  E'kind in (''group_deposit'', ''group_payment'') and payment_method = ''cash''',
  E'kind in (''group_deposit'', ''group_payment'', ''security_deposit'') and payment_method = ''cash''');

-- ============================================================================ cash transfers with their counter account
create or replace function public.record_cash_transfer(p_type text, p_amount_halalas integer, p_reason text,
  p_transfer_account text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  if p_transfer_account not in ('safe', 'bank', 'owner_capital', 'owner_drawings') then
    raise exception 'Choose where the cash comes from or goes to';
  end if;
  v_id := public.record_cash_movement(p_type, p_amount_halalas, p_reason);
  update public.cash_movements set transfer_account = p_transfer_account where id = v_id;
  return v_id;
end $$;

-- ============================================================================ daily market expenses
create or replace function public.guard_drawer_expense_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_limit integer;
begin
  if new.shift_id is null then return new; end if;
  select drawer_expense_limit_halalas into v_limit from public.finance_settings where business_id = new.business_id;
  if v_limit is not null and new.amount_halalas > v_limit then
    raise exception 'Above the drawer spending limit (% halalas); pay it another way and record it for approval', v_limit;
  end if;
  return new;
end $$;
create trigger expenses_drawer_limit before insert on public.expenses
  for each row execute function public.guard_drawer_expense_limit();

create or replace function public.record_market_expense(p_category text, p_description text, p_amount_halalas integer,
  p_payment_method text, p_date_key text, p_vat_halalas integer, p_tax_invoice_ref text, p_supplier_name text,
  p_idempotency_key text, p_shift_id uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  if coalesce(p_vat_halalas, 0) < 0 or coalesce(p_vat_halalas, 0) > p_amount_halalas then
    raise exception 'VAT must be between 0 and the amount';
  end if;
  if coalesce(p_vat_halalas, 0) > 0 and length(trim(coalesce(p_tax_invoice_ref, ''))) = 0 then
    raise exception 'Input VAT needs the supplier''s tax invoice number';
  end if;
  v_id := public.record_expense(p_category, p_description, p_amount_halalas, p_payment_method, p_date_key,
    p_idempotency_key, p_shift_id);
  update public.expenses set vat_halalas = coalesce(p_vat_halalas, 0), tax_invoice_ref = trim(coalesce(p_tax_invoice_ref, '')),
    supplier_name = trim(coalesce(p_supplier_name, ''))
  where id = v_id and approval_status = 'pending';
  return v_id;
end $$;

create or replace function public.attach_expense_evidence(p_expense uuid, p_path text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_e public.expenses;
begin
  select * into v_e from public.expenses where id = p_expense for update;
  if v_e.id is null then raise exception 'Unknown expense'; end if;
  if not (v_e.created_by = auth.uid() or public.has_permission(v_e.business_id, 'finance.expense.record')) then
    raise exception 'Expense recording permission required';
  end if;
  if v_e.approval_status <> 'pending' then raise exception 'Evidence can only be added before the decision'; end if;
  if p_path is null or p_path not like v_e.business_id::text || '/' || v_e.id::text || '/%' then
    raise exception 'Evidence must be stored under this expense';
  end if;
  update public.expenses set evidence_path = p_path where id = v_e.id;
end $$;

create or replace function public.decide_expense(p_expense uuid, p_approve boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_e public.expenses;
  v_threshold integer;
begin
  select * into v_e from public.expenses where id = p_expense for update;
  if v_e.id is null then raise exception 'Unknown expense'; end if;
  if not public.has_permission(v_e.business_id, 'finance.expense.approve') then
    raise exception 'Expense approval permission required';
  end if;
  if v_e.created_by = auth.uid() then raise exception 'An expense must be approved by someone other than the person who recorded it'; end if;
  if v_e.approval_status <> 'pending' then raise exception 'This expense has already been decided'; end if;
  if p_approve then
    select evidence_required_above_halalas into v_threshold from public.finance_settings where business_id = v_e.business_id;
    if v_e.evidence_path is null and (v_threshold is null or v_e.amount_halalas > v_threshold) then
      raise exception 'Attach the receipt or invoice before approving';
    end if;
  elsif length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'A reason is required';
  end if;
  update public.expenses set approval_status = case when p_approve then 'approved' else 'rejected' end,
    approved_by = auth.uid(), approved_at = now(), decision_note = nullif(trim(coalesce(p_note, '')), '')
  where id = v_e.id;
  perform public.write_group_audit(case when p_approve then 'EXPENSE_APPROVED' else 'EXPENSE_REJECTED' end,
    'Expense ' || case when p_approve then 'approved' else 'rejected' end || ': ' || v_e.description, v_e.business_id,
    jsonb_build_object('expense_id', v_e.id, 'amount', v_e.amount_halalas, 'note', p_note));
end $$;

create or replace function public.save_finance_settings(p_business uuid, p_drawer_limit integer, p_evidence_above integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission(p_business, 'business.settings') then raise exception 'Business settings access required'; end if;
  insert into public.finance_settings (business_id, drawer_expense_limit_halalas, evidence_required_above_halalas, updated_by, updated_at)
  values (p_business, p_drawer_limit, p_evidence_above, auth.uid(), now())
  on conflict (business_id) do update set drawer_expense_limit_halalas = excluded.drawer_expense_limit_halalas,
    evidence_required_above_halalas = excluded.evidence_required_above_halalas, updated_by = auth.uid(), updated_at = now();
  perform public.write_group_audit('FINANCE_SETTINGS_CHANGED', 'Expense limits changed', p_business,
    jsonb_build_object('drawer_limit', p_drawer_limit, 'evidence_above', p_evidence_above));
end $$;

-- Evidence files: private bucket, folder = business id / expense id. No update or delete.
insert into storage.buckets (id, name, public) values ('finance-evidence', 'finance-evidence', false)
on conflict (id) do nothing;
create policy finance_evidence_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'finance-evidence'
    and (storage.foldername(name))[1] ~ '^[0-9a-f-]{36}$'
    and public.has_permission(((storage.foldername(name))[1])::uuid, 'finance.expense.record'));
create policy finance_evidence_select on storage.objects for select to authenticated
  using (bucket_id = 'finance-evidence'
    and (storage.foldername(name))[1] ~ '^[0-9a-f-]{36}$'
    and (public.has_permission(((storage.foldername(name))[1])::uuid, 'finance.expense.record')
      or public.has_permission(((storage.foldername(name))[1])::uuid, 'finance.expense.approve')
      or public.has_permission(((storage.foldername(name))[1])::uuid, 'finance.reports')));

-- ============================================================================ bank deposits (safe → bank)
create or replace function public.record_bank_deposit(p_business uuid, p_date date, p_amount_halalas integer,
  p_reference text, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  if not public.has_permission(p_business, 'finance.payment.reconcile') then raise exception 'Reconciliation permission required'; end if;
  select id into v_id from public.bank_deposits where idempotency_key = p_idempotency_key;
  if v_id is not null then return v_id; end if;
  if p_amount_halalas is null or p_amount_halalas <= 0 then raise exception 'Amount must be positive'; end if;
  if p_date > public.riyadh_today() then raise exception 'A deposit cannot be in the future'; end if;
  insert into public.bank_deposits (business_id, deposit_date, amount_halalas, reference, idempotency_key, recorded_by)
  values (p_business, p_date, p_amount_halalas, coalesce(p_reference, ''), p_idempotency_key, auth.uid())
  returning id into v_id;
  perform public.write_group_audit('BANK_DEPOSIT_RECORDED', 'Cash deposited to the bank', p_business,
    jsonb_build_object('amount', p_amount_halalas, 'date', p_date, 'reference', p_reference));
  return v_id;
end $$;

-- ============================================================================ RLS and grants
alter table public.finance_settings enable row level security;
alter table public.bank_deposits enable row level security;
revoke all on public.finance_settings, public.bank_deposits from public, anon, authenticated;
create policy finance_settings_read on public.finance_settings for select to authenticated
  using (public.has_permission(business_id, 'finance.expense.record') or public.has_permission(business_id, 'finance.expense.approve')
         or public.has_permission(business_id, 'business.settings'));
create policy bank_deposits_read on public.bank_deposits for select to authenticated
  using (public.has_permission(business_id, 'finance.payment.reconcile') or public.has_permission(business_id, 'finance.reports'));
grant select on public.finance_settings, public.bank_deposits to authenticated;

-- Expenses: approvers also read them (Phase 3A allowed record + reports).
drop policy if exists expenses_select on public.expenses;
create policy expenses_select on public.expenses for select to authenticated
  using (public.has_permission(business_id, 'finance.expense.record') or public.has_permission(business_id, 'finance.expense.approve')
         or public.has_permission(business_id, 'finance.reports'));

revoke all on function public.ledger_method_key(text, boolean), public.ledger_paid_from_key(text),
  public.ledger_sub_balance(uuid, text, text, uuid, text[]), public.ledger_require_prior(public.posting_events, uuid),
  public.ledger_line(text, bigint, bigint, text, uuid, text, bigint, text), public.ledger_capture(),
  public.ledger_enqueue_history(uuid, date), public.record_security_deposit(uuid, integer, text, text, text),
  public.return_security_deposit(uuid, integer, text, text, text), public.record_cash_transfer(text, integer, text, text),
  public.guard_drawer_expense_limit(),
  public.record_market_expense(text, text, integer, text, text, integer, text, text, text, uuid),
  public.attach_expense_evidence(uuid, text), public.decide_expense(uuid, boolean, text),
  public.save_finance_settings(uuid, integer, integer), public.record_bank_deposit(uuid, date, integer, text, text)
  from public, anon, authenticated;
grant execute on function public.ledger_enqueue_history(uuid, date), public.record_security_deposit(uuid, integer, text, text, text),
  public.return_security_deposit(uuid, integer, text, text, text), public.record_cash_transfer(text, integer, text, text),
  public.record_market_expense(text, text, integer, text, text, integer, text, text, text, uuid),
  public.attach_expense_evidence(uuid, text), public.decide_expense(uuid, boolean, text),
  public.save_finance_settings(uuid, integer, integer), public.record_bank_deposit(uuid, date, integer, text, text)
  to authenticated;
