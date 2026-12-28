-- Phase 3B (3 of 3): financial reports, drill-down, reconciliation (bank, Hala, mada, Visa, cash),
-- inventory valuation and COGS, VAT working report, period closing controls, investor agreements.
-- Read functions check finance.reports per business; nothing here writes business records.

-- ============================================================================ shared helpers
-- Businesses of an entity whose ledger the caller may read (optionally narrowed to one business).
create or replace function public.ledger_readable_businesses(p_entity uuid, p_business uuid default null)
returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare
  v uuid[];
begin
  if p_business is not null then
    if not exists (select 1 from public.businesses where id = p_business and legal_entity_id = p_entity) then
      raise exception 'That business does not belong to this legal entity';
    end if;
    if not public.has_permission(p_business, 'finance.reports') then raise exception 'Financial report access required'; end if;
    return array[p_business];
  end if;
  select coalesce(array_agg(id), '{}') into v from public.businesses
  where legal_entity_id = p_entity and public.has_permission(id, 'finance.reports');
  if cardinality(v) = 0 then raise exception 'Financial report access required'; end if;
  return v;
end $$;

create or replace function public.ledger_is_partial(p_entity uuid, p_allowed uuid[])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.businesses where legal_entity_id = p_entity and not (id = any(p_allowed)));
$$;

-- 'reconciled' only when every month in the range is a closed period; otherwise 'preliminary'.
create or replace function public.ledger_range_status(p_entity uuid, p_from date, p_to date)
returns text language sql stable security definer set search_path = public as $$
  select case when not exists (
      select 1 from generate_series(date_trunc('month', p_from), date_trunc('month', p_to), interval '1 month') m
      where not exists (select 1 from public.accounting_periods ap where ap.legal_entity_id = p_entity
                        and ap.period_start = m::date and ap.status = 'closed'))
    then 'reconciled' else 'preliminary' end;
$$;

create or replace function public.ledger_source_label(p_type text, p_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select case p_type
    when 'order' then (select order_number from public.orders where id = p_id)
    when 'group_order' then (select order_number from public.group_orders where id = p_id)
    when 'refund' then (select refund_number from public.refunds where id = p_id)
    when 'purchase' then (select purchase_number from public.purchases where id = p_id)
    when 'payment' then (select coalesce(o.order_number, g.order_number, r.refund_number, '') || ' · ' || p.kind
                         from public.payments p left join public.orders o on o.id = p.order_id
                         left join public.group_orders g on g.id = p.group_order_id
                         left join public.refunds r on r.id = p.refund_id where p.id = p_id)
    when 'supplier' then (select name from public.suppliers where id = p_id)
    when 'expense' then (select left(description, 60) from public.expenses where id = p_id)
    when 'shift' then (select cashier_name || ' ' || terminal_id from public.shifts where id = p_id)
    else null end;
$$;

-- ============================================================================ trial balance
create or replace function public.ledger_trial_balance(p_entity uuid, p_from date, p_to date,
  p_business uuid default null, p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_allowed uuid[] := public.ledger_readable_businesses(p_entity, p_business);
  v_rows jsonb;
begin
  with l as (
    select jl.account_id, e.entry_date, jl.debit_halalas d, jl.credit_halalas c
    from public.journal_lines jl join public.journal_entries e on e.id = jl.entry_id
    where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed)
      and (p_branch is null or jl.branch_id = p_branch) and e.entry_date <= p_to)
  select coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
           'name_ms', a.name_ms, 'class', a.class, 'subclass', a.subclass, 'normal_balance', a.normal_balance,
           'opening', x.opening, 'debit', x.debit, 'credit', x.credit, 'closing', x.opening + x.debit - x.credit)
           order by a.code), '[]')
    into v_rows
  from public.ledger_accounts a
  join lateral (
    select coalesce(sum(d - c) filter (where entry_date < p_from), 0) opening,
           coalesce(sum(d) filter (where entry_date >= p_from), 0) debit,
           coalesce(sum(c) filter (where entry_date >= p_from), 0) credit
    from l where l.account_id = a.id) x on true
  where a.legal_entity_id = p_entity and (x.opening <> 0 or x.debit <> 0 or x.credit <> 0);
  return jsonb_build_object('status', public.ledger_range_status(p_entity, p_from, p_to),
    'partial', p_business is null and public.ledger_is_partial(p_entity, v_allowed), 'from', p_from, 'to', p_to,
    'rows', v_rows,
    'total_debit', (select coalesce(sum((r->>'debit')::bigint), 0) from jsonb_array_elements(v_rows) r),
    'total_credit', (select coalesce(sum((r->>'credit')::bigint), 0) from jsonb_array_elements(v_rows) r));
end $$;

-- ============================================================================ profit and loss
create or replace function public.ledger_profit_and_loss(p_entity uuid, p_from date, p_to date,
  p_business uuid default null, p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_allowed uuid[] := public.ledger_readable_businesses(p_entity, p_business);
  v_rows jsonb;
  v_sum jsonb;
begin
  with x as (
    select a.id, a.code, a.name, a.name_ar, a.name_ms, a.class, a.subclass,
      sum(case when a.class = 'revenue' then jl.credit_halalas - jl.debit_halalas else jl.debit_halalas - jl.credit_halalas end) amount
    from public.journal_lines jl
    join public.journal_entries e on e.id = jl.entry_id
    join public.ledger_accounts a on a.id = jl.account_id
    where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
      and e.entry_date between p_from and p_to and a.class in ('revenue', 'expense')
    group by a.id)
  select coalesce(jsonb_agg(jsonb_build_object('account_id', id, 'code', code, 'name', name, 'name_ar', name_ar,
           'name_ms', name_ms, 'class', class, 'subclass', subclass, 'amount', amount) order by code), '[]'),
         jsonb_build_object(
           'revenue', coalesce(sum(amount) filter (where subclass = 'revenue'), 0),
           'returns', coalesce(sum(amount) filter (where subclass = 'contra_revenue'), 0),
           'net_revenue', coalesce(sum(amount) filter (where subclass in ('revenue', 'contra_revenue')), 0),
           'cost_of_sales', coalesce(sum(amount) filter (where subclass = 'cost_of_sales'), 0),
           'gross_profit', coalesce(sum(amount) filter (where subclass in ('revenue', 'contra_revenue')), 0)
                           - coalesce(sum(amount) filter (where subclass = 'cost_of_sales'), 0),
           'operating_expenses', coalesce(sum(amount) filter (where subclass = 'operating_expense'), 0),
           'other_income', coalesce(sum(amount) filter (where subclass = 'other_income'), 0),
           'net_result', coalesce(sum(amount) filter (where class = 'revenue'), 0)
                         - coalesce(sum(amount) filter (where class = 'expense'), 0))
    into v_rows, v_sum
  from x;
  return jsonb_build_object('status', public.ledger_range_status(p_entity, p_from, p_to),
    'partial', p_business is null and public.ledger_is_partial(p_entity, v_allowed), 'from', p_from, 'to', p_to,
    'rows', v_rows, 'summary', v_sum);
end $$;

-- ============================================================================ balance sheet
create or replace function public.ledger_balance_sheet(p_entity uuid, p_as_of date,
  p_business uuid default null, p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_allowed uuid[] := public.ledger_readable_businesses(p_entity, p_business);
  v_rows jsonb;
  v_assets bigint;
  v_liabilities bigint;
  v_equity bigint;
  v_result bigint;
begin
  with x as (
    select a.id, a.code, a.name, a.name_ar, a.name_ms, a.class, a.subclass,
      sum(case when a.class = 'asset' then jl.debit_halalas - jl.credit_halalas else jl.credit_halalas - jl.debit_halalas end) amount
    from public.journal_lines jl
    join public.journal_entries e on e.id = jl.entry_id
    join public.ledger_accounts a on a.id = jl.account_id
    where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
      and e.entry_date <= p_as_of
    group by a.id)
  select coalesce(jsonb_agg(jsonb_build_object('account_id', id, 'code', code, 'name', name, 'name_ar', name_ar,
           'name_ms', name_ms, 'class', class, 'subclass', subclass, 'amount', amount) order by code)
           filter (where class in ('asset', 'liability', 'equity') and amount <> 0), '[]'),
         coalesce(sum(amount) filter (where class = 'asset'), 0),
         coalesce(sum(amount) filter (where class = 'liability'), 0),
         coalesce(sum(amount) filter (where class = 'equity'), 0),
         coalesce(sum(amount) filter (where class = 'revenue'), 0) - coalesce(sum(-amount) filter (where class = 'expense'), 0)
    into v_rows, v_assets, v_liabilities, v_equity, v_result
  from x;
  -- Expense amounts above are credit-positive (negative for normal expenses); result = revenue − expenses.
  return jsonb_build_object('status', public.ledger_range_status(p_entity, date_trunc('month', p_as_of)::date, p_as_of),
    'partial', p_business is null and public.ledger_is_partial(p_entity, v_allowed), 'as_of', p_as_of,
    'rows', v_rows, 'total_assets', v_assets, 'total_liabilities', v_liabilities, 'total_equity', v_equity,
    'current_result', v_result, 'balanced', v_assets = v_liabilities + v_equity + v_result);
end $$;

-- ============================================================================ cash flow (direct method)
-- Cash = drawer, safe, transit and bank accounts. Each entry's cash movement is classified by its
-- largest non-cash line. Entries that only move cash between cash accounts are internal transfers,
-- shown separately and never counted as inflows or outflows.
create or replace function public.ledger_cash_flow(p_entity uuid, p_from date, p_to date,
  p_business uuid default null, p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_allowed uuid[] := public.ledger_readable_businesses(p_entity, p_business);
  v_rows jsonb;
  v_opening bigint;
  v_closing bigint;
  v_transfers bigint;
begin
  with lines as (
    select jl.*, e.entry_date, a.subclass, a.code, a.name, a.name_ar, a.name_ms, a.cash_flow_section
    from public.journal_lines jl
    join public.journal_entries e on e.id = jl.entry_id
    join public.ledger_accounts a on a.id = jl.account_id
    where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
      and e.entry_date between p_from and p_to),
  cash as (
    select entry_id, sum(debit_halalas - credit_halalas) delta, sum(debit_halalas + credit_halalas) gross
    from lines where subclass = 'cash' group by entry_id),
  counter as (
    select distinct on (entry_id) entry_id, code, name, name_ar, name_ms, coalesce(cash_flow_section, 'operating') section
    from lines where subclass <> 'cash'
    order by entry_id, (debit_halalas + credit_halalas) desc, line_no)
  select coalesce(jsonb_agg(jsonb_build_object('section', section, 'code', code, 'name', name, 'name_ar', name_ar,
           'name_ms', name_ms, 'inflow', inflow, 'outflow', outflow) order by section, code), '[]')
    into v_rows
  from (select c2.section, c2.code, c2.name, c2.name_ar, c2.name_ms,
               sum(greatest(c1.delta, 0)) inflow, sum(greatest(-c1.delta, 0)) outflow
        from cash c1 join counter c2 using (entry_id)
        group by c2.section, c2.code, c2.name, c2.name_ar, c2.name_ms) s;
  select coalesce(sum(c.gross) / 2, 0) into v_transfers
  from (select entry_id, sum(debit_halalas + credit_halalas) gross from public.journal_lines jl
        join public.journal_entries e on e.id = jl.entry_id
        where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
          and e.entry_date between p_from and p_to
        group by entry_id
        having bool_and(jl.account_id in (select id from public.ledger_accounts where legal_entity_id = p_entity and subclass = 'cash'))) c;
  select coalesce(sum(jl.debit_halalas - jl.credit_halalas) filter (where e.entry_date < p_from), 0),
         coalesce(sum(jl.debit_halalas - jl.credit_halalas), 0)
    into v_opening, v_closing
  from public.journal_lines jl join public.journal_entries e on e.id = jl.entry_id
  join public.ledger_accounts a on a.id = jl.account_id
  where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
    and a.subclass = 'cash' and e.entry_date <= p_to;
  return jsonb_build_object('status', public.ledger_range_status(p_entity, p_from, p_to),
    'partial', p_business is null and public.ledger_is_partial(p_entity, v_allowed), 'from', p_from, 'to', p_to,
    'rows', v_rows, 'opening_cash', v_opening, 'closing_cash', v_closing, 'net_change', v_closing - v_opening,
    'internal_transfers', v_transfers);
end $$;

-- ============================================================================ drill-down
create or replace function public.ledger_account_lines(p_account uuid, p_from date, p_to date,
  p_business uuid default null, p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_entity uuid;
  v_allowed uuid[];
  v_opening bigint;
begin
  select legal_entity_id into v_entity from public.ledger_accounts where id = p_account;
  if v_entity is null then raise exception 'Unknown account'; end if;
  v_allowed := public.ledger_readable_businesses(v_entity, p_business);
  select coalesce(sum(jl.debit_halalas - jl.credit_halalas), 0) into v_opening
  from public.journal_lines jl join public.journal_entries e on e.id = jl.entry_id
  where jl.account_id = p_account and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
    and e.entry_date < p_from;
  return jsonb_build_object('account', (select to_jsonb(a) from public.ledger_accounts a where a.id = p_account),
    'opening', v_opening,
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('entry_id', e.id, 'entry_number', e.entry_number,
        'entry_date', e.entry_date, 'source_date', e.source_date, 'description', e.description, 'kind', e.kind,
        'source_type', e.source_type, 'source_id', e.source_id,
        'source_label', public.ledger_source_label(e.source_type, e.source_id),
        'subledger_type', jl.subledger_type, 'subledger_label', public.ledger_source_label(jl.subledger_type, jl.subledger_id),
        'business_id', jl.business_id, 'debit', jl.debit_halalas, 'credit', jl.credit_halalas, 'memo', jl.memo)
        order by e.entry_date, e.entry_number, jl.line_no), '[]')
      from public.journal_lines jl join public.journal_entries e on e.id = jl.entry_id
      where jl.account_id = p_account and jl.business_id = any(v_allowed) and (p_branch is null or jl.branch_id = p_branch)
        and e.entry_date between p_from and p_to));
end $$;

create or replace function public.ledger_entry_detail(p_entry uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_entry public.journal_entries;
begin
  select * into v_entry from public.journal_entries where id = p_entry;
  if v_entry.id is null or not public.has_permission(v_entry.business_id, 'finance.reports') then
    raise exception 'Financial report access required';
  end if;
  return to_jsonb(v_entry) || jsonb_build_object(
    'source_label', public.ledger_source_label(v_entry.source_type, v_entry.source_id),
    'prepared_by_name', (select name from public.profiles where id = v_entry.prepared_by),
    'approved_by_name', (select name from public.profiles where id = v_entry.approved_by),
    'reversed_by', (select entry_number from public.journal_entries where reverses_entry_id = v_entry.id),
    'reverses', (select entry_number from public.journal_entries where id = v_entry.reverses_entry_id),
    'lines', (select jsonb_agg(jsonb_build_object('line_no', l.line_no, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
        'name_ms', a.name_ms, 'debit', l.debit_halalas, 'credit', l.credit_halalas, 'tax_code', l.tax_code,
        'vat_base', l.vat_base_halalas, 'subledger_type', l.subledger_type,
        'subledger_label', public.ledger_source_label(l.subledger_type, l.subledger_id), 'memo', l.memo) order by l.line_no)
      from public.journal_lines l join public.ledger_accounts a on a.id = l.account_id where l.entry_id = v_entry.id));
end $$;

-- ============================================================================ receivables, payables, advances, deposits
create or replace function public.ledger_subledger(p_entity uuid, p_kind text, p_as_of date, p_business uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_allowed uuid[] := public.ledger_readable_businesses(p_entity, p_business);
  v_key text;
  v_sign integer;
begin
  v_key := case p_kind when 'receivables' then 'ar.customers' when 'payables' then 'ap.suppliers'
    when 'advances' then 'deposits.customers' when 'security_deposits' then 'deposits.security' end;
  if v_key is null then raise exception 'Unknown subledger'; end if;
  v_sign := case when p_kind = 'receivables' then 1 else -1 end;   -- receivables are debit balances
  return jsonb_build_object('kind', p_kind, 'as_of', p_as_of,
    'status', public.ledger_range_status(p_entity, date_trunc('month', p_as_of)::date, p_as_of),
    'rows', (select coalesce(jsonb_agg(row_to_json(t)::jsonb order by t.balance desc), '[]') from (
      select jl.subledger_type, jl.subledger_id, public.ledger_source_label(jl.subledger_type, jl.subledger_id) label,
        sum(v_sign * (jl.debit_halalas - jl.credit_halalas)) balance,
        sum(v_sign * (jl.debit_halalas - jl.credit_halalas)) filter (where p_as_of - e.entry_date <= 30) d0_30,
        sum(v_sign * (jl.debit_halalas - jl.credit_halalas)) filter (where p_as_of - e.entry_date between 31 and 60) d31_60,
        sum(v_sign * (jl.debit_halalas - jl.credit_halalas)) filter (where p_as_of - e.entry_date between 61 and 90) d61_90,
        sum(v_sign * (jl.debit_halalas - jl.credit_halalas)) filter (where p_as_of - e.entry_date > 90) d90_plus,
        min(e.entry_date) first_date
      from public.journal_lines jl join public.journal_entries e on e.id = jl.entry_id
      join public.businesses b on b.id = jl.business_id
      where jl.legal_entity_id = p_entity and jl.business_id = any(v_allowed) and e.entry_date <= p_as_of
        and jl.account_id = public.ledger_account_for(p_entity, jl.business_id, v_key)
      group by jl.subledger_type, jl.subledger_id
      having sum(jl.debit_halalas - jl.credit_halalas) <> 0) t));
end $$;

-- ============================================================================ VAT working report (per legal entity; never submitted)
create or replace function public.ledger_vat_working(p_entity uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_le public.legal_entities;
begin
  if not public.ledger_entity_can(p_entity, 'finance.reports') then
    raise exception 'Financial report access is required for every business of this legal entity';
  end if;
  select * into v_le from public.legal_entities where id = p_entity;
  return jsonb_build_object('legal_entity', v_le.name, 'vat_status', v_le.vat_status, 'vat_number', v_le.vat_number,
    'vat_return_period', v_le.vat_return_period, 'from', p_from, 'to', p_to,
    'status', public.ledger_range_status(p_entity, p_from, p_to),
    'rows', (select coalesce(jsonb_agg(row_to_json(t)::jsonb order by t.side, t.tax_code), '[]') from (
      select case when a.code = '1410' or l.tax_code in ('purchase', 'expense') then 'input' else 'output' end side,
        coalesce(l.tax_code, 'adjustment') tax_code,
        sum(coalesce(l.vat_base_halalas, 0) * case when l.debit_halalas > 0 and a.normal_balance = 'credit' then -1
                                                   when l.credit_halalas > 0 and a.normal_balance = 'debit' then -1 else 1 end) base,
        sum(case when a.normal_balance = 'credit' then l.credit_halalas - l.debit_halalas else l.debit_halalas - l.credit_halalas end) vat,
        count(*) lines
      from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
      join public.ledger_accounts a on a.id = l.account_id
      where l.legal_entity_id = p_entity and e.entry_date between p_from and p_to
        and a.id in (public.ledger_account_for(p_entity, null, 'vat.output'), public.ledger_account_for(p_entity, null, 'vat.input'))
      group by 1, 2) t),
    'output_vat', (select coalesce(sum(l.credit_halalas - l.debit_halalas), 0) from public.journal_lines l
       join public.journal_entries e on e.id = l.entry_id
       where l.legal_entity_id = p_entity and e.entry_date between p_from and p_to
         and l.account_id = public.ledger_account_for(p_entity, null, 'vat.output')),
    'input_vat', (select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) from public.journal_lines l
       join public.journal_entries e on e.id = l.entry_id
       where l.legal_entity_id = p_entity and e.entry_date between p_from and p_to
         and l.account_id = public.ledger_account_for(p_entity, null, 'vat.input')),
    'note', 'Working report from the ledger. It is not a VAT return and is never submitted from this system.');
end $$;

-- ============================================================================ inventory valuation and COGS (periodic weighted average)
create table public.inventory_valuations (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  period_start date not null,
  inventory_id uuid not null references public.inventory(id),
  quantity numeric not null,
  unit_cost numeric,
  value_halalas bigint,
  costed boolean not null,
  draft_id uuid references public.journal_drafts(id),
  created_at timestamptz not null default now(),
  unique (business_id, period_start, inventory_id)
);

-- Proposal only: closing quantities are the current stock quantities (run it right after the month-end
-- count). Items with no cost basis stay uncosted and are listed; no cost is invented.
create or replace function public.ledger_inventory_valuation(p_business uuid, p_period_start date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_entity uuid;
  v_end date := (p_period_start + interval '1 month' - interval '1 day')::date;
  v_prev date := (p_period_start - interval '1 month')::date;
  v_items jsonb;
  v_ledger bigint;
  v_closing bigint;
begin
  if not public.has_permission(p_business, 'finance.reports') then raise exception 'Financial report access required'; end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  if v_entity is null then raise exception 'Legal entity not configured for this business'; end if;
  with purchased as (
    select pi.inventory_id, sum(pi.quantity) qty, sum(pi.total_halalas) value
    from public.purchase_items pi join public.purchases pu on pu.id = pi.purchase_id
    where pu.business_id = p_business and pu.date_key::date between p_period_start and v_end
    group by pi.inventory_id),
  opening as (
    select inventory_id, quantity qty, value_halalas value, costed
    from public.inventory_valuations where business_id = p_business and period_start = v_prev),
  calc as (
    select i.id, i.name, i.unit, i.quantity closing_qty,
      coalesce(o.qty, 0) opening_qty, o.value opening_value, coalesce(o.costed, false) opening_costed,
      coalesce(p.qty, 0) purchased_qty, coalesce(p.value, 0) purchased_value,
      case
        when coalesce(o.qty, 0) > 0 and coalesce(o.costed, false) and coalesce(o.qty, 0) + coalesce(p.qty, 0) > 0
          then (o.value + coalesce(p.value, 0))::numeric / (o.qty + coalesce(p.qty, 0))
        when coalesce(o.qty, 0) = 0 and coalesce(p.qty, 0) > 0 then coalesce(p.value, 0)::numeric / p.qty
        when (o.inventory_id is null or not o.costed) and coalesce(p.qty, 0) > 0 then coalesce(p.value, 0)::numeric / p.qty
        else null end unit_cost
    from public.inventory i
    left join purchased p on p.inventory_id = i.id
    left join opening o on o.inventory_id = i.id
    where i.business_id = p_business and (i.quantity <> 0 or p.qty is not null or o.qty is not null))
  select coalesce(jsonb_agg(jsonb_build_object('inventory_id', id, 'name', name, 'unit', unit,
           'opening_qty', opening_qty, 'opening_value', opening_value, 'purchased_qty', purchased_qty,
           'purchased_value', purchased_value, 'closing_qty', closing_qty, 'unit_cost', round(unit_cost, 4),
           'closing_value', case when unit_cost is null then null else round(closing_qty * unit_cost)::bigint end,
           'costed', unit_cost is not null or closing_qty = 0,
           'warning', case when unit_cost is null and closing_qty <> 0 then 'no_cost_basis'
                           when not opening_costed and opening_qty > 0 then 'opening_uncosted' end) order by name), '[]'),
         coalesce(sum(case when unit_cost is null then 0 else round(closing_qty * unit_cost)::bigint end), 0)
    into v_items, v_closing
  from calc;
  select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) into v_ledger
  from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
  where l.business_id = p_business and e.entry_date <= v_end
    and l.account_id = public.ledger_account_for(v_entity, p_business, 'inventory.food');
  return jsonb_build_object('business_id', p_business, 'period_start', p_period_start, 'period_end', v_end,
    'items', v_items, 'closing_value', v_closing, 'ledger_inventory', v_ledger, 'cogs', v_ledger - v_closing,
    'uncosted_items', (select count(*) from jsonb_array_elements(v_items) x where not (x->>'costed')::boolean));
end $$;

create or replace function public.ledger_propose_cogs(p_business uuid, p_period_start date, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_val jsonb;
  v_cogs bigint;
  v_entity uuid;
  v_id uuid;
  v_end date := (p_period_start + interval '1 month' - interval '1 day')::date;
begin
  if not public.has_permission(p_business, 'finance.journal.post') then raise exception 'Journal posting permission required'; end if;
  select id into v_id from public.journal_drafts where idempotency_key = p_idempotency_key;
  if v_id is not null then return v_id; end if;
  if exists (select 1 from public.journal_drafts where business_id = p_business and kind = 'cogs'
             and entry_date = v_end and status in ('submitted', 'posted')) then
    raise exception 'Cost of goods sold for this month is already prepared';
  end if;
  v_val := public.ledger_inventory_valuation(p_business, p_period_start);
  v_cogs := (v_val->>'cogs')::bigint;
  if v_cogs = 0 then raise exception 'No cost of goods sold to post for this month'; end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  insert into public.journal_drafts (legal_entity_id, business_id, kind, entry_date, description, lines, meta,
    idempotency_key, prepared_by)
  values (v_entity, p_business, 'cogs', v_end,
    'Cost of goods sold ' || to_char(p_period_start, 'YYYY-MM') || ' (periodic weighted average)',
    jsonb_build_array(
      jsonb_build_object('account_id', public.ledger_account_for(v_entity, p_business, 'cogs.food'),
        'debit', greatest(v_cogs, 0), 'credit', greatest(-v_cogs, 0), 'memo', 'Opening + purchases − closing count'),
      jsonb_build_object('account_id', public.ledger_account_for(v_entity, p_business, 'inventory.food'),
        'debit', greatest(-v_cogs, 0), 'credit', greatest(v_cogs, 0), 'memo', 'Closing inventory at weighted average')),
    jsonb_build_object('valuation', v_val), p_idempotency_key, auth.uid())
  returning id into v_id;
  perform public.write_group_audit('COGS_PROPOSED', 'Cost of goods sold proposed', p_business,
    jsonb_build_object('draft_id', v_id, 'cogs', v_cogs, 'uncosted_items', v_val->'uncosted_items'));
  return v_id;
end $$;

-- Called when an approved COGS journal posts: keeps the month-end valuation as next month's opening.
create or replace function public.ledger_save_valuation(p_draft public.journal_drafts)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.inventory_valuations (business_id, period_start, inventory_id, quantity, unit_cost, value_halalas, costed, draft_id)
  select p_draft.business_id, (p_draft.meta->'valuation'->>'period_start')::date, (x->>'inventory_id')::uuid,
    (x->>'closing_qty')::numeric, (x->>'unit_cost')::numeric, (x->>'closing_value')::bigint, (x->>'costed')::boolean, p_draft.id
  from jsonb_array_elements(p_draft.meta->'valuation'->'items') x
  on conflict (business_id, period_start, inventory_id) do nothing;
end $$;

-- ============================================================================ reconciliation records
create table public.account_reconciliations (
  id uuid primary key default gen_random_uuid(),
  period_id uuid not null references public.accounting_periods(id),
  account_id uuid not null references public.ledger_accounts(id),
  statement_balance_halalas bigint not null,
  ledger_balance_halalas bigint not null,
  difference_halalas bigint not null,
  explanation text,
  prepared_by uuid not null references auth.users(id),
  prepared_at timestamptz not null default now(),
  unique (period_id, account_id),
  check (difference_halalas = 0 or length(trim(coalesce(explanation, ''))) >= 5)
);

create or replace function public.ledger_reconcile_account(p_period uuid, p_account uuid, p_statement_balance bigint,
  p_explanation text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_period public.accounting_periods;
  v_ledger bigint;
begin
  select * into v_period from public.accounting_periods where id = p_period;
  if v_period.id is null then raise exception 'Unknown period'; end if;
  if v_period.status = 'closed' then raise exception 'That accounting period is closed'; end if;
  if not public.ledger_entity_can(v_period.legal_entity_id, 'finance.payment.reconcile') then
    raise exception 'Reconciliation permission required for this legal entity';
  end if;
  if not exists (select 1 from public.ledger_accounts where id = p_account and legal_entity_id = v_period.legal_entity_id and reconcile) then
    raise exception 'That account is not reconciled';
  end if;
  select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) into v_ledger
  from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
  where l.account_id = p_account and e.entry_date <= v_period.period_end;
  if v_ledger <> p_statement_balance and length(trim(coalesce(p_explanation, ''))) < 5 then
    raise exception 'Explain the difference of % halalas', p_statement_balance - v_ledger;
  end if;
  insert into public.account_reconciliations (period_id, account_id, statement_balance_halalas, ledger_balance_halalas,
    difference_halalas, explanation, prepared_by)
  values (p_period, p_account, p_statement_balance, v_ledger, p_statement_balance - v_ledger, nullif(trim(p_explanation), ''), auth.uid())
  on conflict (period_id, account_id) do update set statement_balance_halalas = excluded.statement_balance_halalas,
    ledger_balance_halalas = excluded.ledger_balance_halalas, difference_halalas = excluded.difference_halalas,
    explanation = excluded.explanation, prepared_by = excluded.prepared_by, prepared_at = now();
  perform public.write_group_audit('ACCOUNT_RECONCILED', 'Account reconciled', null,
    jsonb_build_object('period_id', p_period, 'account_id', p_account, 'difference', p_statement_balance - v_ledger));
  return jsonb_build_object('ledger_balance', v_ledger, 'statement_balance', p_statement_balance,
    'difference', p_statement_balance - v_ledger);
end $$;

-- Hala / mada / Visa: what the system took electronically vs what settlement reports say, per day.
create or replace function public.ledger_clearing_report(p_business uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_entity uuid;
begin
  if not (public.has_permission(p_business, 'finance.payment.reconcile') or public.has_permission(p_business, 'finance.reports')) then
    raise exception 'Reconciliation permission required';
  end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  return jsonb_build_object('from', p_from, 'to', p_to,
    'days', (select coalesce(jsonb_agg(row_to_json(t)::jsonb order by t.business_date, t.method), '[]') from (
      with sys as (
        select business_date::date business_date, case when payment_method in ('visa', 'card') then 'card' else payment_method end method,
          sum(amount_halalas) filter (where direction = 'in') taken,
          sum(amount_halalas) filter (where direction = 'out') refunded
        from public.payments where business_id = p_business and status = 'completed'
          and payment_method in ('mada', 'visa', 'card', 'apple_pay') and business_date::date between p_from and p_to
        group by 1, 2),
      rep as (
        select business_date::date business_date, case when payment_method in ('visa', 'card') then 'card' else payment_method end method,
          sum(reported_gross_halalas) gross, sum(reported_refunds_halalas) refunds, sum(fees_halalas) fees,
          sum(reported_net_halalas) net, string_agg(distinct terminal_id, ', ') terminals
        from public.settlement_reports where business_id = p_business and business_date::date between p_from and p_to
        group by 1, 2)
      select coalesce(s.business_date, r.business_date) business_date, coalesce(s.method, r.method) method,
        coalesce(s.taken, 0) system_taken, coalesce(s.refunded, 0) system_refunded,
        r.gross reported_gross, r.refunds reported_refunds, r.fees, r.net, r.terminals,
        case when r.gross is null then 'missing_report'
             when coalesce(s.taken, 0) - coalesce(s.refunded, 0) = r.gross - r.refunds then 'matched'
             else 'difference' end status,
        (coalesce(r.gross, 0) - coalesce(r.refunds, 0)) - (coalesce(s.taken, 0) - coalesce(s.refunded, 0)) difference
      from sys s full join rep r on r.business_date = s.business_date and r.method = s.method) t),
    'clearing_balances', (select coalesce(jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name, 'name_ar', a.name_ar,
        'name_ms', a.name_ms, 'balance', x.balance) order by a.code), '[]')
      from public.ledger_accounts a
      join lateral (select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) balance
                    from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
                    where l.account_id = a.id and l.business_id = p_business and e.entry_date <= p_to) x on true
      where a.legal_entity_id = v_entity and a.code in ('1210', '1211', '1212', '1213', '1220')));
end $$;

-- Daily cash closing: shifts of the day, counted cash, safe balance, bank deposits.
create or replace function public.finance_daily_cash(p_business uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_entity uuid;
begin
  if not (public.has_permission(p_business, 'finance.payment.reconcile') or public.has_permission(p_business, 'finance.reports')) then
    raise exception 'Reconciliation permission required';
  end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  return jsonb_build_object('date', p_date,
    'shifts', (select coalesce(jsonb_agg(jsonb_build_object('shift_id', s.id, 'cashier', s.cashier_name, 'terminal', s.terminal_id,
        'status', s.status, 'opening', s.opening_cash_halalas, 'expected', s.expected_cash_halalas,
        'counted', s.actual_cash_halalas, 'difference', s.cash_difference_halalas) order by s.opened_at), '[]')
      from public.shifts s where s.business_id = p_business
        and (public.business_date_key(s.opened_at)::date = p_date or public.business_date_key(s.closed_at)::date = p_date)),
    'deposits', (select coalesce(jsonb_agg(to_jsonb(d) order by d.created_at), '[]') from public.bank_deposits d
      where d.business_id = p_business and d.deposit_date = p_date),
    'safe_balance', (select coalesce(sum(l.debit_halalas - l.credit_halalas), 0)
      from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
      where l.business_id = p_business and e.entry_date <= p_date
        and l.account_id = public.ledger_account_for(v_entity, p_business, 'cash.safe')),
    'unreviewed_shifts', (select count(*) from public.shifts where business_id = p_business and status = 'closed'
      and public.business_date_key(closed_at)::date <= p_date),
    'open_shifts', (select count(*) from public.shifts where business_id = p_business and status = 'open'));
end $$;

-- ============================================================================ statement import and matching
create table public.statement_imports (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  account_id uuid not null references public.ledger_accounts(id),
  source text not null check (source in ('bank', 'hala', 'mada', 'visa', 'other')),
  file_name text not null check (length(file_name) between 1 and 200),
  file_sha256 text not null check (file_sha256 ~ '^[0-9a-f]{64}$'),
  line_count integer not null,
  period_from date,
  period_to date,
  imported_by uuid not null references auth.users(id),
  imported_at timestamptz not null default now(),
  unique (account_id, file_sha256)
);
create table public.statement_lines (
  id uuid primary key default gen_random_uuid(),
  import_id uuid not null references public.statement_imports(id),
  line_no integer not null,
  value_date date not null,
  description text not null default '' check (length(description) <= 300),
  reference text not null default '' check (length(reference) <= 120),
  amount_halalas bigint not null check (amount_halalas <> 0),
  match_status text not null default 'unmatched' check (match_status in ('unmatched', 'matched', 'ignored')),
  matched_line_id uuid unique references public.journal_lines(id),
  matched_by uuid references auth.users(id),
  matched_at timestamptz,
  note text,
  unique (import_id, line_no)
);

create or replace function public.finance_import_statement(p_account uuid, p_source text, p_file_name text,
  p_sha256 text, p_lines jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_entity uuid;
  v_id uuid;
begin
  select legal_entity_id into v_entity from public.ledger_accounts where id = p_account and reconcile;
  if v_entity is null then raise exception 'That account is not reconciled'; end if;
  if not public.ledger_entity_can(v_entity, 'finance.payment.reconcile') then
    raise exception 'Reconciliation permission required for this legal entity';
  end if;
  if exists (select 1 from public.statement_imports where account_id = p_account and file_sha256 = lower(p_sha256)) then
    raise exception 'This file has already been imported';
  end if;
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 or jsonb_array_length(p_lines) > 5000 then
    raise exception 'The statement must have between 1 and 5000 lines';
  end if;
  insert into public.statement_imports (legal_entity_id, account_id, source, file_name, file_sha256, line_count,
    period_from, period_to, imported_by)
  select v_entity, p_account, p_source, p_file_name, lower(p_sha256), jsonb_array_length(p_lines),
    min((x->>'date')::date), max((x->>'date')::date), auth.uid()
  from jsonb_array_elements(p_lines) x
  returning id into v_id;
  insert into public.statement_lines (import_id, line_no, value_date, description, reference, amount_halalas)
  select v_id, row_number() over (), (x->>'date')::date, left(coalesce(x->>'description', ''), 300),
    left(coalesce(x->>'reference', ''), 120), (x->>'amount_halalas')::bigint
  from jsonb_array_elements(p_lines) x;
  perform public.write_group_audit('STATEMENT_IMPORTED', 'Statement imported: ' || p_file_name, null,
    jsonb_build_object('import_id', v_id, 'account_id', p_account, 'lines', jsonb_array_length(p_lines)));
  return v_id;
end $$;

-- Suggestions only: same account, same amount, within three days, not yet matched. A person confirms.
create or replace function public.finance_statement_suggestions(p_import uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_imp public.statement_imports;
begin
  select * into v_imp from public.statement_imports where id = p_import;
  if v_imp.id is null or not public.ledger_entity_can(v_imp.legal_entity_id, 'finance.payment.reconcile') then
    raise exception 'Reconciliation permission required for this legal entity';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('statement_line_id', s.id, 'line_no', s.line_no,
      'value_date', s.value_date, 'description', s.description, 'reference', s.reference, 'amount', s.amount_halalas,
      'match_status', s.match_status, 'matched_line_id', s.matched_line_id,
      'candidates', (select coalesce(jsonb_agg(jsonb_build_object('journal_line_id', l.id, 'entry_number', e.entry_number,
          'entry_date', e.entry_date, 'description', e.description) order by abs(e.entry_date - s.value_date)), '[]')
        from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
        where l.account_id = v_imp.account_id and l.debit_halalas - l.credit_halalas = s.amount_halalas
          and abs(e.entry_date - s.value_date) <= 3
          and not exists (select 1 from public.statement_lines m where m.matched_line_id = l.id))) order by s.line_no), '[]')
    from public.statement_lines s where s.import_id = p_import);
end $$;

create or replace function public.finance_match_statement_line(p_line uuid, p_journal_line uuid, p_ignore_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_line public.statement_lines;
  v_imp public.statement_imports;
  v_jl public.journal_lines;
begin
  select * into v_line from public.statement_lines where id = p_line for update;
  if v_line.id is null then raise exception 'Unknown statement line'; end if;
  select * into v_imp from public.statement_imports where id = v_line.import_id;
  if not public.ledger_entity_can(v_imp.legal_entity_id, 'finance.payment.reconcile') then
    raise exception 'Reconciliation permission required for this legal entity';
  end if;
  if v_line.match_status <> 'unmatched' then raise exception 'This statement line is already handled'; end if;
  if p_journal_line is null then
    if length(trim(coalesce(p_ignore_note, ''))) < 5 then raise exception 'Explain why this line is ignored'; end if;
    update public.statement_lines set match_status = 'ignored', note = trim(p_ignore_note), matched_by = auth.uid(), matched_at = now()
    where id = p_line;
    return;
  end if;
  select * into v_jl from public.journal_lines where id = p_journal_line;
  if v_jl.account_id is distinct from v_imp.account_id then raise exception 'The journal line is on another account'; end if;
  if v_jl.debit_halalas - v_jl.credit_halalas <> v_line.amount_halalas then raise exception 'Amounts do not match'; end if;
  update public.statement_lines set match_status = 'matched', matched_line_id = p_journal_line, matched_by = auth.uid(),
    matched_at = now() where id = p_line;
end $$;

-- ============================================================================ period closing controls
create or replace function public.ledger_period_checklist(p_period uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_p public.accounting_periods;
  v_biz uuid[];
  v_checks jsonb := '[]';
  n integer;
begin
  select * into v_p from public.accounting_periods where id = p_period;
  if v_p.id is null then raise exception 'Unknown period'; end if;
  if not public.ledger_entity_visible(v_p.legal_entity_id) then raise exception 'Financial report access required'; end if;
  select coalesce(array_agg(id), '{}') into v_biz from public.businesses where legal_entity_id = v_p.legal_entity_id;

  select count(*) into n from public.accounting_periods
  where legal_entity_id = v_p.legal_entity_id and period_start < v_p.period_start and status <> 'closed';
  v_checks := v_checks || jsonb_build_object('code', 'previous_closed', 'ok', n = 0, 'count', n);
  select count(*) into n from public.posting_events
  where business_id = any(v_biz) and status in ('pending', 'failed', 'blocked') and event_date <= v_p.period_end;
  v_checks := v_checks || jsonb_build_object('code', 'posting_queue', 'ok', n = 0, 'count', n);
  select count(*) into n from public.journal_drafts
  where legal_entity_id = v_p.legal_entity_id and status = 'submitted' and entry_date <= v_p.period_end;
  v_checks := v_checks || jsonb_build_object('code', 'journals_waiting', 'ok', n = 0, 'count', n);
  select count(*) into n from public.shifts
  where business_id = any(v_biz) and (status = 'open' and public.business_date_key(opened_at)::date <= v_p.period_end
     or status = 'closed' and public.business_date_key(closed_at)::date <= v_p.period_end);
  v_checks := v_checks || jsonb_build_object('code', 'shifts_reviewed', 'ok', n = 0, 'count', n);
  select count(*) into n from public.expenses
  where business_id = any(v_biz) and approval_status = 'pending' and date_key::date <= v_p.period_end;
  v_checks := v_checks || jsonb_build_object('code', 'expenses_decided', 'ok', n = 0, 'count', n);
  select count(*) into n from public.ledger_accounts a
  where a.legal_entity_id = v_p.legal_entity_id and a.reconcile
    and exists (select 1 from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
                where l.account_id = a.id and e.entry_date <= v_p.period_end)
    and not exists (select 1 from public.account_reconciliations r where r.period_id = v_p.id and r.account_id = a.id);
  v_checks := v_checks || jsonb_build_object('code', 'accounts_reconciled', 'ok', n = 0, 'count', n);
  select count(*) into n from unnest(v_biz) b
  where exists (select 1 from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
                where l.business_id = b and l.debit_halalas > 0 and e.entry_date between v_p.period_start and v_p.period_end
                  and l.account_id = public.ledger_account_for(v_p.legal_entity_id, b, 'inventory.food'))
    and not exists (select 1 from public.journal_entries e where e.business_id = b and e.kind = 'cogs'
                    and e.entry_date between v_p.period_start and v_p.period_end);
  v_checks := v_checks || jsonb_build_object('code', 'cogs_posted', 'ok', n = 0, 'count', n);
  select count(*) into n from public.journal_entries e
  where e.period_id = v_p.id and e.total_halalas <> (select sum(debit_halalas) from public.journal_lines where entry_id = e.id);
  v_checks := v_checks || jsonb_build_object('code', 'ledger_balanced', 'ok', n = 0, 'count', n);
  return jsonb_build_object('period', to_jsonb(v_p), 'checks', v_checks,
    'ready', not exists (select 1 from jsonb_array_elements(v_checks) c where not (c->>'ok')::boolean));
end $$;

create or replace function public.ledger_close_period(p_period uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_p public.accounting_periods;
  v_check jsonb;
begin
  select * into v_p from public.accounting_periods where id = p_period for update;
  if v_p.id is null then raise exception 'Unknown period'; end if;
  if not public.ledger_entity_can(v_p.legal_entity_id, 'finance.period.close') then
    raise exception 'Period closing permission required for this legal entity';
  end if;
  if v_p.status = 'closed' then return jsonb_build_object('status', 'closed'); end if;
  if v_p.period_end >= public.riyadh_today() then raise exception 'A month can be closed only after it has ended'; end if;
  v_check := public.ledger_period_checklist(p_period);
  if not (v_check->>'ready')::boolean then
    raise exception 'The period cannot be closed yet: %', (select string_agg(c->>'code' || ' (' || (c->>'count') || ')', ', ')
      from jsonb_array_elements(v_check->'checks') c where not (c->>'ok')::boolean);
  end if;
  update public.accounting_periods set status = 'closed', closed_by = auth.uid(), closed_at = now(), close_summary = v_check
  where id = p_period;
  perform public.write_group_audit('PERIOD_CLOSED', 'Accounting period closed ' || to_char(v_p.period_start, 'YYYY-MM'), null,
    jsonb_build_object('period_id', p_period, 'legal_entity_id', v_p.legal_entity_id));
  return jsonb_build_object('status', 'closed');
end $$;

create or replace function public.ledger_request_reopen(p_period uuid, p_reason text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_p public.accounting_periods;
  v_id uuid;
begin
  select * into v_p from public.accounting_periods where id = p_period;
  if v_p.id is null or v_p.status <> 'closed' then raise exception 'Only a closed period can be reopened'; end if;
  if not public.ledger_entity_can(v_p.legal_entity_id, 'finance.period.close') then
    raise exception 'Period closing permission required for this legal entity';
  end if;
  if exists (select 1 from public.accounting_periods where legal_entity_id = v_p.legal_entity_id
             and period_start > v_p.period_start and status = 'closed') then
    raise exception 'Reopen the later closed months first';
  end if;
  if exists (select 1 from public.period_reopen_requests where period_id = p_period and status = 'pending') then
    raise exception 'A reopening request is already waiting';
  end if;
  insert into public.period_reopen_requests (period_id, reason, requested_by) values (p_period, trim(p_reason), auth.uid())
  returning id into v_id;
  perform public.write_group_audit('PERIOD_REOPEN_REQUESTED', 'Reopening requested for ' || to_char(v_p.period_start, 'YYYY-MM'),
    null, jsonb_build_object('period_id', p_period, 'reason', trim(p_reason)));
  return v_id;
end $$;

create or replace function public.ledger_decide_reopen(p_request uuid, p_approve boolean, p_note text default '')
returns void language plpgsql security definer set search_path = public as $$
declare
  v_r public.period_reopen_requests;
  v_p public.accounting_periods;
begin
  select * into v_r from public.period_reopen_requests where id = p_request for update;
  if v_r.id is null or v_r.status <> 'pending' then raise exception 'No pending reopening request'; end if;
  select * into v_p from public.accounting_periods where id = v_r.period_id for update;
  if not public.ledger_entity_can(v_p.legal_entity_id, 'finance.period.close') then
    raise exception 'Period closing permission required for this legal entity';
  end if;
  if v_r.requested_by = auth.uid() then raise exception 'Reopening must be approved by someone other than the requester'; end if;
  update public.period_reopen_requests set status = case when p_approve then 'approved' else 'rejected' end,
    decided_by = auth.uid(), decided_at = now(), decision_note = nullif(trim(coalesce(p_note, '')), '')
  where id = p_request;
  if p_approve then
    update public.accounting_periods set status = 'open', closed_by = null, closed_at = null where id = v_p.id;
  end if;
  perform public.write_group_audit(case when p_approve then 'PERIOD_REOPENED' else 'PERIOD_REOPEN_REJECTED' end,
    'Reopening ' || case when p_approve then 'approved' else 'rejected' end || ' for ' || to_char(v_p.period_start, 'YYYY-MM'),
    null, jsonb_build_object('period_id', v_p.id, 'request_id', p_request, 'reason', v_r.reason));
end $$;

-- ============================================================================ investors (no hard-coded terms, no automatic payouts)
create table public.investor_agreements (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  investor_name text not null check (length(trim(investor_name)) between 2 and 160),
  investor_user_id uuid references auth.users(id),
  profit_share_basis_points integer check (profit_share_basis_points between 1 and 10000),
  capital_halalas bigint check (capital_halalas >= 0),
  starts_on date,
  ends_on date,
  document_reference text not null default '' check (length(document_reference) <= 300),
  status text not null default 'draft' check (status in ('draft', 'active', 'ended')),
  notes text not null default '' check (length(notes) <= 1000),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_on is null or starts_on is null or ends_on >= starts_on)
);
create table public.distribution_proposals (
  id uuid primary key default gen_random_uuid(),
  agreement_id uuid not null references public.investor_agreements(id),
  business_id uuid not null references public.businesses(id),
  period_from date not null,
  period_to date not null,
  base_result_halalas bigint not null,
  amount_halalas bigint not null check (amount_halalas > 0),
  working jsonb not null,
  status text not null default 'proposed' check (status in ('proposed', 'approved', 'rejected')),
  proposed_by uuid not null references auth.users(id),
  proposed_at timestamptz not null default now(),
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  decision_note text,
  journal_entry_id uuid references public.journal_entries(id),
  check (decided_by is null or decided_by <> proposed_by)
);

create or replace function public.save_investor_agreement(p_id uuid, p_business uuid, p_investor_name text,
  p_profit_share_bps integer, p_capital_halalas bigint, p_starts_on date, p_ends_on date, p_document text,
  p_status text, p_notes text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id;
begin
  if not public.has_permission(p_business, 'finance.investor.manage') then raise exception 'Investor management permission required'; end if;
  if p_status not in ('draft', 'active', 'ended') then raise exception 'Invalid status'; end if;
  if v_id is null then
    insert into public.investor_agreements (business_id, investor_name, profit_share_basis_points, capital_halalas, starts_on,
      ends_on, document_reference, status, notes, created_by)
    values (p_business, trim(p_investor_name), p_profit_share_bps, p_capital_halalas, p_starts_on, p_ends_on,
      coalesce(p_document, ''), p_status, coalesce(p_notes, ''), auth.uid())
    returning id into v_id;
  else
    update public.investor_agreements set investor_name = trim(p_investor_name), profit_share_basis_points = p_profit_share_bps,
      capital_halalas = p_capital_halalas, starts_on = p_starts_on, ends_on = p_ends_on, document_reference = coalesce(p_document, ''),
      status = p_status, notes = coalesce(p_notes, ''), updated_at = now()
    where id = v_id and business_id = p_business;
    if not found then raise exception 'Unknown agreement'; end if;
  end if;
  perform public.write_group_audit('INVESTOR_AGREEMENT_SAVED', 'Investor agreement saved: ' || trim(p_investor_name), p_business,
    jsonb_build_object('agreement_id', v_id, 'status', p_status));
  return v_id;
end $$;

-- A proposal uses only closed, reconciled months, shows its working, and needs separate approval.
create or replace function public.propose_distribution(p_agreement uuid, p_from date, p_to date, p_amount_halalas bigint default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_a public.investor_agreements;
  v_entity uuid;
  v_pl jsonb;
  v_base bigint;
  v_amount bigint;
  v_id uuid;
begin
  select * into v_a from public.investor_agreements where id = p_agreement;
  if v_a.id is null then raise exception 'Unknown agreement'; end if;
  if not public.has_permission(v_a.business_id, 'finance.investor.manage') then raise exception 'Investor management permission required'; end if;
  if v_a.status <> 'active' then raise exception 'The agreement is not active'; end if;
  select legal_entity_id into v_entity from public.businesses where id = v_a.business_id;
  if public.ledger_range_status(v_entity, p_from, p_to) <> 'reconciled' then
    raise exception 'Distributions use closed, reconciled months only';
  end if;
  v_pl := public.ledger_profit_and_loss(v_entity, p_from, p_to, v_a.business_id, null);
  v_base := (v_pl->'summary'->>'net_result')::bigint;
  if v_base <= 0 then raise exception 'There is no profit to distribute for these months'; end if;
  v_amount := coalesce(p_amount_halalas,
    case when v_a.profit_share_basis_points is not null then round(v_base::numeric * v_a.profit_share_basis_points / 10000)::bigint end);
  if v_amount is null then raise exception 'The agreement has no profit share; enter the amount to propose'; end if;
  if v_amount <= 0 or v_amount > v_base then raise exception 'The amount must be positive and not more than the profit'; end if;
  insert into public.distribution_proposals (agreement_id, business_id, period_from, period_to, base_result_halalas,
    amount_halalas, working, proposed_by)
  values (v_a.id, v_a.business_id, p_from, p_to, v_base, v_amount,
    jsonb_build_object('profit_and_loss', v_pl->'summary', 'profit_share_basis_points', v_a.profit_share_basis_points,
      'manual_amount', p_amount_halalas is not null), auth.uid())
  returning id into v_id;
  perform public.write_group_audit('DISTRIBUTION_PROPOSED', 'Profit distribution proposed for ' || v_a.investor_name,
    v_a.business_id, jsonb_build_object('proposal_id', v_id, 'amount', v_amount, 'base', v_base));
  return v_id;
end $$;

create or replace function public.decide_distribution(p_proposal uuid, p_approve boolean, p_note text default '')
returns void language plpgsql security definer set search_path = public as $$
declare
  v_d public.distribution_proposals;
  v_a public.investor_agreements;
  v_entry uuid;
begin
  select * into v_d from public.distribution_proposals where id = p_proposal for update;
  if v_d.id is null or v_d.status <> 'proposed' then raise exception 'No pending proposal'; end if;
  if not public.has_permission(v_d.business_id, 'finance.distribution.approve') then
    raise exception 'Distribution approval permission required';
  end if;
  if v_d.proposed_by = auth.uid() then raise exception 'A distribution must be approved by someone other than the proposer'; end if;
  select * into v_a from public.investor_agreements where id = v_d.agreement_id;
  if p_approve then
    -- Approval creates a payable, never a payment.
    v_entry := public.ledger_post(v_d.business_id, null, public.riyadh_today(), 'distribution', 'distribution', v_d.id,
      'approved', 'distribution:' || v_d.id, 'Profit distribution approved for ' || v_a.investor_name,
      jsonb_build_array(public.ledger_line('equity.retained', v_d.amount_halalas, 0, 'investor', v_a.id),
                        public.ledger_line('distributions.payable', 0, v_d.amount_halalas, 'investor', v_a.id)),
      v_d.proposed_by, auth.uid(), null, null);
  end if;
  update public.distribution_proposals set status = case when p_approve then 'approved' else 'rejected' end,
    decided_by = auth.uid(), decided_at = now(), decision_note = nullif(trim(coalesce(p_note, '')), ''), journal_entry_id = v_entry
  where id = p_proposal;
  perform public.write_group_audit(case when p_approve then 'DISTRIBUTION_APPROVED' else 'DISTRIBUTION_REJECTED' end,
    'Profit distribution decided for ' || v_a.investor_name, v_d.business_id,
    jsonb_build_object('proposal_id', p_proposal, 'amount', v_d.amount_halalas));
end $$;

-- ============================================================================ dashboard, completeness, exports
create or replace function public.ledger_dashboard(p_entity uuid, p_business uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_allowed uuid[] := public.ledger_readable_businesses(p_entity, p_business);
  v_today date := public.riyadh_today();
  v_month date := date_trunc('month', public.riyadh_today())::date;
  v_le public.legal_entities;
begin
  select * into v_le from public.legal_entities where id = p_entity;
  return jsonb_build_object(
    'legal_entity', jsonb_build_object('id', v_le.id, 'name', v_le.name, 'vat_status', v_le.vat_status,
      'ledger_start_date', v_le.ledger_start_date, 'vat_number', v_le.vat_number),
    'queue', (select coalesce(jsonb_object_agg(status, n), '{}') from (select status, count(*) n from public.posting_events
      where business_id = any(v_allowed) group by status) q),
    'month', public.ledger_profit_and_loss(p_entity, v_month, v_today, p_business, null)->'summary',
    'month_status', public.ledger_range_status(p_entity, v_month, v_today),
    'cash', (select coalesce(jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name, 'name_ar', a.name_ar, 'name_ms', a.name_ms,
        'balance', b.balance) order by a.code), '[]')
      from public.ledger_accounts a join lateral (select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) balance
        from public.journal_lines l where l.account_id = a.id and l.business_id = any(v_allowed)) b on true
      where a.legal_entity_id = p_entity and a.reconcile),
    'pending_expenses', (select count(*) from public.expenses where business_id = any(v_allowed) and approval_status = 'pending'),
    'pending_journals', (select count(*) from public.journal_drafts where business_id = any(v_allowed) and status = 'submitted'),
    'periods', (select coalesce(jsonb_agg(to_jsonb(p) order by p.period_start desc), '[]') from (
      select * from public.accounting_periods where legal_entity_id = p_entity order by period_start desc limit 6) p));
end $$;

-- Source records of the range with no posting event (e.g. before Phase 3B, or a failed capture).
create or replace function public.ledger_completeness(p_business uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission(p_business, 'finance.reports') then raise exception 'Financial report access required'; end if;
  return jsonb_build_object(
    'orders_without_event', (select count(*) from public.orders o where o.business_id = p_business
       and o.date_key::date between p_from and p_to
       and not exists (select 1 from public.posting_events e where e.source_type = 'order' and e.source_id = o.id)),
    'payments_without_event', (select count(*) from public.payments p where p.business_id = p_business and p.kind <> 'sale'
       and p.business_date::date between p_from and p_to
       and not exists (select 1 from public.posting_events e where e.source_type = 'payment' and e.source_id = p.id)),
    'refunds_without_event', (select count(*) from public.refunds r where r.business_id = p_business and r.status = 'approved'
       and r.business_date::date between p_from and p_to
       and not exists (select 1 from public.posting_events e where e.source_type = 'refund' and e.source_id = r.id)),
    'events', (select coalesce(jsonb_object_agg(status, n), '{}') from (select status, count(*) n from public.posting_events
       where business_id = p_business and event_date between p_from and p_to group by status) x));
end $$;

create or replace function public.ledger_log_export(p_report text, p_entity uuid, p_business uuid, p_params jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.ledger_readable_businesses(p_entity, p_business);
  perform public.write_group_audit('FINANCE_EXPORT', 'Financial report exported: ' || left(p_report, 60), p_business,
    jsonb_build_object('report', p_report, 'legal_entity_id', p_entity, 'params', p_params));
end $$;

-- ============================================================================ what the finance screens may show
-- Legal entities the caller can work with, their businesses and branches, and which finance actions
-- the caller holds there. Read-only; only entities with at least one visible finance permission appear.
create or replace function public.ledger_my_entities()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_perms text[] := array['finance.summary', 'finance.reports', 'finance.journal.post', 'finance.adjustment.approve',
    'finance.period.close', 'finance.payment.reconcile', 'finance.expense.approve', 'finance.investor.manage',
    'finance.distribution.approve', 'business.settings'];
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  return jsonb_build_object(
    'entities', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id, 'name', e.name, 'legal_name_en', e.legal_name_en, 'vat_number', e.vat_number,
        'vat_status', e.vat_status, 'vat_return_period', e.vat_return_period, 'ledger_start_date', e.ledger_start_date,
        'can', (select coalesce(jsonb_agg(p), '[]'::jsonb) from unnest(v_perms) p where public.ledger_entity_can(e.id, p)),
        'businesses', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', b.id, 'code', b.code, 'name', b.name, 'name_ar', b.name_ar, 'name_ms', b.name_ms,
            'business_type', b.business_type,
            'can', (select coalesce(jsonb_agg(p), '[]'::jsonb) from unnest(v_perms) p where public.has_permission(b.id, p)),
            'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', br.id, 'code', br.code, 'name', br.name) order by br.code), '[]'::jsonb)
                         from public.branches br where br.business_id = b.id and br.active)
          ) order by b.code), '[]'::jsonb)
          from public.businesses b
          where b.legal_entity_id = e.id and b.active
            and exists (select 1 from unnest(v_perms) p where p like 'finance.%' and public.has_permission(b.id, p)))
      ) order by e.name)
      from public.legal_entities e
      where exists (select 1 from public.businesses b where b.legal_entity_id = e.id and b.active
                    and exists (select 1 from unnest(v_perms) p where p like 'finance.%' and public.has_permission(b.id, p)))
         or public.has_group_permission('finance.reports')), '[]'::jsonb),
    'unlinked', coalesce((
      select jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'name_ar', b.name_ar, 'name_ms', b.name_ms)
                       order by b.code)
      from public.businesses b
      where b.legal_entity_id is null and b.active
        and exists (select 1 from unnest(v_perms) p where p like 'finance.%' and public.has_permission(b.id, p))), '[]'::jsonb));
end $$;

-- ============================================================================ RLS and grants
alter table public.inventory_valuations enable row level security;
alter table public.account_reconciliations enable row level security;
alter table public.statement_imports enable row level security;
alter table public.statement_lines enable row level security;
alter table public.investor_agreements enable row level security;
alter table public.distribution_proposals enable row level security;
revoke all on public.inventory_valuations, public.account_reconciliations, public.statement_imports, public.statement_lines,
  public.investor_agreements, public.distribution_proposals from public, anon, authenticated;
create policy inventory_valuations_read on public.inventory_valuations for select to authenticated
  using (public.has_permission(business_id, 'finance.reports'));
create policy account_reconciliations_read on public.account_reconciliations for select to authenticated
  using (exists (select 1 from public.accounting_periods p where p.id = period_id and public.ledger_entity_visible(p.legal_entity_id)));
create policy statement_imports_read on public.statement_imports for select to authenticated
  using (public.ledger_entity_can(legal_entity_id, 'finance.payment.reconcile') or public.ledger_entity_visible(legal_entity_id));
create policy statement_lines_read on public.statement_lines for select to authenticated
  using (exists (select 1 from public.statement_imports i where i.id = import_id
    and (public.ledger_entity_can(i.legal_entity_id, 'finance.payment.reconcile') or public.ledger_entity_visible(i.legal_entity_id))));
create policy investor_agreements_read on public.investor_agreements for select to authenticated
  using (public.has_permission(business_id, 'finance.investor.manage') or public.has_permission(business_id, 'finance.distribution.approve')
         or investor_user_id = auth.uid());
create policy distribution_proposals_read on public.distribution_proposals for select to authenticated
  using (public.has_permission(business_id, 'finance.investor.manage') or public.has_permission(business_id, 'finance.distribution.approve'));
grant select on public.inventory_valuations, public.account_reconciliations, public.statement_imports, public.statement_lines,
  public.investor_agreements, public.distribution_proposals to authenticated;

revoke all on function public.ledger_readable_businesses(uuid, uuid), public.ledger_is_partial(uuid, uuid[]),
  public.ledger_range_status(uuid, date, date), public.ledger_source_label(text, uuid),
  public.ledger_trial_balance(uuid, date, date, uuid, uuid), public.ledger_profit_and_loss(uuid, date, date, uuid, uuid),
  public.ledger_balance_sheet(uuid, date, uuid, uuid), public.ledger_cash_flow(uuid, date, date, uuid, uuid),
  public.ledger_account_lines(uuid, date, date, uuid, uuid), public.ledger_entry_detail(uuid),
  public.ledger_subledger(uuid, text, date, uuid), public.ledger_vat_working(uuid, date, date),
  public.ledger_inventory_valuation(uuid, date), public.ledger_propose_cogs(uuid, date, text),
  public.ledger_save_valuation(public.journal_drafts), public.ledger_reconcile_account(uuid, uuid, bigint, text),
  public.ledger_clearing_report(uuid, date, date), public.finance_daily_cash(uuid, date),
  public.finance_import_statement(uuid, text, text, text, jsonb), public.finance_statement_suggestions(uuid),
  public.finance_match_statement_line(uuid, uuid, text), public.ledger_period_checklist(uuid), public.ledger_close_period(uuid),
  public.ledger_request_reopen(uuid, text), public.ledger_decide_reopen(uuid, boolean, text),
  public.save_investor_agreement(uuid, uuid, text, integer, bigint, date, date, text, text, text),
  public.propose_distribution(uuid, date, date, bigint), public.decide_distribution(uuid, boolean, text),
  public.ledger_dashboard(uuid, uuid), public.ledger_completeness(uuid, date, date), public.ledger_log_export(text, uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.ledger_trial_balance(uuid, date, date, uuid, uuid),
  public.ledger_profit_and_loss(uuid, date, date, uuid, uuid), public.ledger_balance_sheet(uuid, date, uuid, uuid),
  public.ledger_cash_flow(uuid, date, date, uuid, uuid), public.ledger_account_lines(uuid, date, date, uuid, uuid),
  public.ledger_entry_detail(uuid), public.ledger_subledger(uuid, text, date, uuid), public.ledger_vat_working(uuid, date, date),
  public.ledger_inventory_valuation(uuid, date), public.ledger_propose_cogs(uuid, date, text),
  public.ledger_reconcile_account(uuid, uuid, bigint, text), public.ledger_clearing_report(uuid, date, date),
  public.finance_daily_cash(uuid, date), public.finance_import_statement(uuid, text, text, text, jsonb),
  public.finance_statement_suggestions(uuid), public.finance_match_statement_line(uuid, uuid, text),
  public.ledger_period_checklist(uuid), public.ledger_close_period(uuid), public.ledger_request_reopen(uuid, text),
  public.ledger_decide_reopen(uuid, boolean, text),
  public.save_investor_agreement(uuid, uuid, text, integer, bigint, date, date, text, text, text),
  public.propose_distribution(uuid, date, date, bigint), public.decide_distribution(uuid, boolean, text),
  public.ledger_dashboard(uuid, uuid), public.ledger_completeness(uuid, date, date), public.ledger_log_export(text, uuid, uuid, jsonb)
  to authenticated;

revoke all on function public.ledger_my_entities() from public, anon, authenticated;
grant execute on function public.ledger_my_entities() to authenticated;
