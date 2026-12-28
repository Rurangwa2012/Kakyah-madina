-- Phase 3C — accounting integrity, historical migration workflow and activation controls (additive).
--   1. Live posting stays OFF until an entity is explicitly activated after accountant verification.
--   2. Period closing cannot race with postings (period row locks).
--   3. Every expense in the migration window is posted or listed — none is silently excluded.
--   4. Purchases paid from a cash drawer go through the drawer and the shift's expected cash.
--   5. Supplier credit notes.
--   6. Owner transactions (capital, drawings, reimbursements, loans, other payments) with approval.
--   7. Reconciliation items: explained (outstanding settlements, deposits in transit, ...) vs unexplained.
--   8. Opening balance workbook → one opening journal, approved by a second person.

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

-- ================================================================ 1. activation (live ledger off by default)
alter table public.legal_entities
  add column if not exists ledger_active boolean not null default false,
  add column if not exists ledger_activated_by uuid references auth.users(id),
  add column if not exists ledger_activated_at timestamptz;

create table public.ledger_activation_reviews (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  verified_by uuid not null references auth.users(id),
  verified_at timestamptz not null default clock_timestamp(),
  checklist jsonb not null,
  note text not null check (length(trim(note)) between 5 and 1000)
);

-- Only the activation function may switch the ledger on (or anything without a client session).
create or replace function public.guard_ledger_activation()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.ledger_active is distinct from old.ledger_active and public.is_client_request()
     and coalesce(current_setting('kakyah.ledger_activation', true), '') <> 'on' then
    raise exception 'The ledger is switched on only through the activation step';
  end if;
  if old.ledger_active and new.ledger_start_date is distinct from old.ledger_start_date then
    raise exception 'The accounting cutoff date cannot change after activation';
  end if;
  return new;
end $$;
drop trigger if exists legal_entities_ledger_activation on public.legal_entities;
create trigger legal_entities_ledger_activation before update on public.legal_entities
  for each row execute function public.guard_ledger_activation();

select pg_temp.patch_function('public.ledger_post(uuid, uuid, date, text, text, uuid, text, text, text, jsonb, uuid, uuid, uuid, uuid)'::regprocedure,
  E'    raise exception ''The date is before the accounting cutoff date'';\n  end if;\n',
  E'    raise exception ''The date is before the accounting cutoff date'';\n  end if;\n'
  || E'  if p_kind = ''automatic'' and not v_le.ledger_active then\n'
  || E'    raise exception ''Live posting is not activated for this legal entity'' using errcode = ''KY001'';\n  end if;\n');

-- ================================================================ 2. period locks (no posting into a period being closed)
select pg_temp.patch_function('public.ledger_period_for(uuid, date)'::regprocedure,
  'select * into v_period from public.accounting_periods where legal_entity_id = p_entity and period_start = v_start;',
  'select * into v_period from public.accounting_periods where legal_entity_id = p_entity and period_start = v_start for share;');

-- ================================================================ 3–6. new sources and posting rules
alter table public.posting_events drop constraint if exists posting_events_source_type_check;
alter table public.posting_events add constraint posting_events_source_type_check check (source_type in ('order', 'payment',
  'refund', 'group_order', 'shift', 'cash_movement', 'expense', 'purchase', 'supplier_payment', 'settlement', 'bank_deposit',
  'distribution', 'supplier_credit', 'owner_transaction'));

-- Drawer purchases: a supplier payment can come from the cashier's open shift.
alter table public.supplier_payments add column if not exists shift_id uuid references public.shifts(id);

select pg_temp.patch_function('public.shift_cash_breakdown(uuid)'::regprocedure,
  E'  from public.expenses where shift_id = p_shift_id and payment_method = ''cash'';',
  E'  from public.expenses where shift_id = p_shift_id and payment_method = ''cash'';\n'
  || E'  -- Purchases paid from the drawer leave the drawer like expenses.\n'
  || E'  cash_expenses := cash_expenses + coalesce((select sum(amount_halalas) from public.supplier_payments where shift_id = p_shift_id), 0)::integer;');

create or replace function public.pay_supplier_from_drawer(p_purchase_id uuid, p_amount_halalas integer, p_reference text,
  p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_prof public.profiles := public.active_staff();
  v_purchase public.purchases;
  v_shift uuid;
  v_limit integer;
  v_id uuid;
begin
  select * into v_purchase from public.purchases where id = p_purchase_id;
  if v_purchase.id is null then raise exception 'Unknown purchase'; end if;
  if not (public.is_owner() or public.has_permission(v_purchase.business_id, 'restaurant.inventory.manage')) then
    raise exception 'Inventory management permission required';
  end if;
  if p_idempotency_key is not null then
    select id into v_id from public.supplier_payments where idempotency_key = p_idempotency_key;
    if v_id is not null then return v_id; end if;
  end if;
  v_shift := public.current_open_shift(v_prof.id);
  if v_shift is null then raise exception 'Open a shift before paying from the drawer'; end if;
  select drawer_expense_limit_halalas into v_limit from public.finance_settings where business_id = v_purchase.business_id;
  if v_limit is not null and p_amount_halalas > v_limit then
    raise exception 'Above the drawer spending limit (% halalas); pay it another way', v_limit;
  end if;
  v_id := public.supplier_payment_internal(p_purchase_id, p_amount_halalas, 'cash', coalesce(p_reference, ''),
    p_idempotency_key, v_prof);
  update public.supplier_payments set shift_id = v_shift where id = v_id;
  return v_id;
end $$;

-- Supplier credit notes (returns, price corrections). Reduce what is owed, inventory and input VAT.
create table public.supplier_credit_notes (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  supplier_id uuid not null references public.suppliers(id),
  purchase_id uuid references public.purchases(id),
  credit_date date not null,
  amount_halalas integer not null check (amount_halalas > 0),
  vat_halalas integer not null default 0 check (vat_halalas >= 0),
  supplier_reference text not null check (length(trim(supplier_reference)) between 1 and 120),
  reason text not null check (length(trim(reason)) between 3 and 300),
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  check (vat_halalas <= amount_halalas)
);

create or replace function public.record_supplier_credit_note(p_supplier uuid, p_purchase uuid, p_date date,
  p_amount_halalas integer, p_vat_halalas integer, p_supplier_reference text, p_reason text, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_business uuid;
  v_purchase public.purchases;
  v_id uuid;
begin
  select id into v_id from public.supplier_credit_notes where idempotency_key = p_idempotency_key;
  if v_id is not null then return v_id; end if;
  select business_id into v_business from public.suppliers where id = p_supplier;
  if v_business is null then raise exception 'Unknown supplier'; end if;
  if not (public.has_permission(v_business, 'finance.expense.record') or public.has_permission(v_business, 'restaurant.inventory.manage')) then
    raise exception 'Purchasing or expense permission required';
  end if;
  if p_purchase is not null then
    select * into v_purchase from public.purchases where id = p_purchase;
    if v_purchase.id is null or v_purchase.supplier_id <> p_supplier then raise exception 'The purchase is not from this supplier'; end if;
    if (select coalesce(sum(amount_halalas), 0) from public.supplier_credit_notes where purchase_id = p_purchase) + p_amount_halalas
       > v_purchase.total_halalas then
      raise exception 'Credit notes would exceed the purchase total';
    end if;
    if (select coalesce(sum(vat_halalas), 0) from public.supplier_credit_notes where purchase_id = p_purchase) + coalesce(p_vat_halalas, 0)
       > v_purchase.vat_halalas then
      raise exception 'Credit notes would exceed the VAT of the purchase';
    end if;
  end if;
  if p_date is null or p_date > public.riyadh_today() then raise exception 'The credit note date cannot be in the future'; end if;
  insert into public.supplier_credit_notes (business_id, supplier_id, purchase_id, credit_date, amount_halalas, vat_halalas,
    supplier_reference, reason, idempotency_key, created_by)
  values (v_business, p_supplier, p_purchase, p_date, p_amount_halalas, coalesce(p_vat_halalas, 0), trim(p_supplier_reference),
    trim(p_reason), p_idempotency_key, auth.uid())
  returning id into v_id;
  perform public.write_group_audit('SUPPLIER_CREDIT_NOTE', 'Supplier credit note recorded: ' || trim(p_supplier_reference),
    v_business, jsonb_build_object('credit_note_id', v_id, 'amount', p_amount_halalas, 'vat', p_vat_halalas));
  return v_id;
end $$;

-- Owner transactions: money between the business and its owner(s), never through a cash drawer,
-- recorded by one person and approved by another before anything is posted.
create table public.owner_transactions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id),
  kind text not null check (kind in ('capital_contribution', 'drawing', 'reimbursement', 'loan_from_owner',
    'loan_repayment', 'other_payment')),
  owner_name text not null check (length(trim(owner_name)) between 2 and 160),
  amount_halalas bigint not null check (amount_halalas > 0),
  money_account text not null check (money_account in ('safe', 'bank')),
  occurred_on date not null,
  description text not null check (length(trim(description)) between 3 and 500),
  evidence_reference text not null check (length(trim(evidence_reference)) between 3 and 300),
  expense_category text,
  vat_halalas bigint not null default 0 check (vat_halalas >= 0),
  tax_invoice_ref text not null default '',
  account_id uuid references public.ledger_accounts(id),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default now(),
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  decision_note text,
  check (decided_by is null or decided_by <> recorded_by),
  check (kind <> 'reimbursement' or expense_category is not null),
  check (kind <> 'other_payment' or account_id is not null),
  check (vat_halalas = 0 or (kind = 'reimbursement' and length(trim(tax_invoice_ref)) > 0 and vat_halalas <= amount_halalas))
);

create or replace function public.record_owner_transaction(p_business uuid, p_kind text, p_owner_name text,
  p_amount_halalas bigint, p_money_account text, p_occurred_on date, p_description text, p_evidence text,
  p_expense_category text, p_vat_halalas bigint, p_tax_invoice_ref text, p_account uuid, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_entity uuid;
begin
  if not public.has_permission(p_business, 'finance.journal.post') then raise exception 'Journal posting permission required'; end if;
  select id into v_id from public.owner_transactions where idempotency_key = p_idempotency_key;
  if v_id is not null then return v_id; end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  if p_occurred_on is null or p_occurred_on > public.riyadh_today() then raise exception 'The date cannot be in the future'; end if;
  if p_kind = 'other_payment' and not exists (select 1 from public.ledger_accounts where id = p_account and legal_entity_id = v_entity
       and active and class in ('expense', 'equity', 'liability')) then
    raise exception 'Choose the expense, equity or liability account for this payment';
  end if;
  if p_kind = 'loan_repayment' then
    if p_amount_halalas > (select coalesce(sum(l.credit_halalas - l.debit_halalas), 0) from public.journal_lines l
                           where l.business_id = p_business
                             and l.account_id = public.ledger_account_for(v_entity, p_business, 'financing.owner_loans')) then
      raise exception 'Repayment is more than the owner loan recorded in the ledger';
    end if;
  end if;
  insert into public.owner_transactions (business_id, kind, owner_name, amount_halalas, money_account, occurred_on, description,
    evidence_reference, expense_category, vat_halalas, tax_invoice_ref, account_id, idempotency_key, recorded_by)
  values (p_business, p_kind, trim(p_owner_name), p_amount_halalas, p_money_account, p_occurred_on, trim(p_description),
    trim(coalesce(p_evidence, '')), nullif(p_expense_category, ''), coalesce(p_vat_halalas, 0), trim(coalesce(p_tax_invoice_ref, '')),
    case when p_kind = 'other_payment' then p_account end, p_idempotency_key, auth.uid())
  returning id into v_id;
  perform public.write_group_audit('OWNER_TRANSACTION_RECORDED', 'Owner transaction recorded (' || p_kind || ')', p_business,
    jsonb_build_object('owner_transaction_id', v_id, 'kind', p_kind, 'amount', p_amount_halalas));
  return v_id;
end $$;

create or replace function public.decide_owner_transaction(p_id uuid, p_approve boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_t public.owner_transactions;
begin
  select * into v_t from public.owner_transactions where id = p_id for update;
  if v_t.id is null then raise exception 'Unknown owner transaction'; end if;
  if not public.has_permission(v_t.business_id, 'finance.adjustment.approve') then
    raise exception 'Adjustment approval permission required';
  end if;
  if v_t.recorded_by = auth.uid() then raise exception 'An owner transaction must be approved by someone other than the person who recorded it'; end if;
  if v_t.status <> 'pending' then raise exception 'This owner transaction has already been decided'; end if;
  if not p_approve and length(trim(coalesce(p_note, ''))) < 3 then raise exception 'A reason is required'; end if;
  update public.owner_transactions set status = case when p_approve then 'approved' else 'rejected' end,
    decided_by = auth.uid(), decided_at = now(), decision_note = nullif(trim(coalesce(p_note, '')), '')
  where id = p_id;
  perform public.write_group_audit(case when p_approve then 'OWNER_TRANSACTION_APPROVED' else 'OWNER_TRANSACTION_REJECTED' end,
    'Owner transaction decided (' || v_t.kind || ')', v_t.business_id,
    jsonb_build_object('owner_transaction_id', p_id, 'amount', v_t.amount_halalas));
end $$;

-- Drawer cash no longer goes to or comes from owners directly (use owner transactions from the safe or bank).
create or replace function public.record_cash_transfer(p_type text, p_amount_halalas integer, p_reason text,
  p_transfer_account text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  if p_transfer_account in ('owner_capital', 'owner_drawings') then
    raise exception 'Money to or from owners is recorded in Finance → Owner transactions, from the safe or the bank';
  end if;
  if p_transfer_account not in ('safe', 'bank') then
    raise exception 'Choose where the cash comes from or goes to';
  end if;
  v_id := public.record_cash_movement(p_type, p_amount_halalas, p_reason);
  update public.cash_movements set transfer_account = p_transfer_account where id = v_id;
  return v_id;
end $$;

-- New chart account for owner loans (copied to every entity; mapping key financing.owner_loans).
insert into public.account_templates (code, name, name_ar, name_ms, class, subclass, normal_balance, cash_flow_section,
  reconcile, mapping_keys, sort_order)
values ('2630', 'Loans from owners', 'قروض من الملاك', 'Pinjaman daripada pemilik', 'liability', 'noncurrent_liability',
  'credit', 'financing', false, array['financing.owner_loans'], 2630)
on conflict (code) do nothing;
do $$ begin perform public.ledger_seed_entity(id) from public.legal_entities; end $$;

-- Capture triggers for the new sources.
create or replace function public.ledger_capture_phase3c()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'supplier_credit_notes' then
    perform public.ledger_enqueue(new.business_id, 'supplier_credit', new.id, 'recorded', new.credit_date);
  elsif tg_table_name = 'owner_transactions' and new.status = 'approved' and old.status = 'pending' then
    perform public.ledger_enqueue(new.business_id, 'owner_transaction', new.id, 'approved', new.occurred_on);
  end if;
  return null;
end $$;
create trigger supplier_credit_notes_ledger after insert on public.supplier_credit_notes
  for each row execute function public.ledger_capture_phase3c();
create trigger owner_transactions_ledger after update on public.owner_transactions
  for each row execute function public.ledger_capture_phase3c();

-- Posting rules: legacy expenses, drawer supplier payments, credit notes, owner transactions.
select pg_temp.patch_function('public.ledger_build_event(public.posting_events)'::regprocedure,
  E'    if p_event.source_event in (''recorded'', ''approved'') then',
  E'    if p_event.source_event in (''recorded'', ''approved'', ''legacy'') then');
select pg_temp.patch_function('public.ledger_build_event(public.posting_events)'::regprocedure,
  E'      public.ledger_line(public.ledger_paid_from_key(sp.payment_method), 0, sp.amount_halalas, null, null, null, null, sp.reference));',
  E'      case when sp.shift_id is not null then public.ledger_line(''cash.drawer'', 0, sp.amount_halalas, ''shift'', sp.shift_id, null, null, sp.reference)\n'
  || E'           else public.ledger_line(public.ledger_paid_from_key(sp.payment_method), 0, sp.amount_halalas, null, null, null, null, sp.reference) end);');
select pg_temp.patch_function('public.ledger_build_event(public.posting_events)'::regprocedure,
  E'  v_settled bigint;\n',
  E'  v_settled bigint;\n  cn public.supplier_credit_notes;\n  ot public.owner_transactions;\n  v_money text;\n');
select pg_temp.patch_function('public.ledger_build_event(public.posting_events)'::regprocedure,
  E'  else\n    raise exception ''No posting rule for %''',
  E'  -- ---------------------------------------------------------------- supplier credit notes (Phase 3C)\n'
  || E'  when ''supplier_credit'' then\n'
  || E'    select * into cn from public.supplier_credit_notes where id = p_event.source_id;\n'
  || E'    v_lines := jsonb_build_array(\n'
  || E'      public.ledger_line(''ap.suppliers'', cn.amount_halalas, 0, ''supplier'', cn.supplier_id, null, null, cn.supplier_reference),\n'
  || E'      public.ledger_line(''inventory.food'', 0, cn.amount_halalas - cn.vat_halalas, ''supplier'', cn.supplier_id),\n'
  || E'      public.ledger_line(''vat.input'', 0, cn.vat_halalas, ''supplier'', cn.supplier_id, ''purchase'', -(cn.amount_halalas - cn.vat_halalas)));\n'
  || E'    v_date := cn.credit_date; v_desc := ''Supplier credit note '' || cn.supplier_reference;\n'
  || E'  -- ---------------------------------------------------------------- owner transactions (Phase 3C)\n'
  || E'  when ''owner_transaction'' then\n'
  || E'    select * into ot from public.owner_transactions where id = p_event.source_id;\n'
  || E'    if ot.status <> ''approved'' then raise exception ''Owner transaction not approved'' using errcode = ''KY002''; end if;\n'
  || E'    v_money := case ot.money_account when ''bank'' then ''bank.main'' else ''cash.safe'' end;\n'
  || E'    v_lines := case ot.kind\n'
  || E'      when ''capital_contribution'' then jsonb_build_array(public.ledger_line(v_money, ot.amount_halalas, 0),\n'
  || E'                                                    public.ledger_line(''equity.capital'', 0, ot.amount_halalas))\n'
  || E'      when ''drawing'' then jsonb_build_array(public.ledger_line(''equity.drawings'', ot.amount_halalas, 0),\n'
  || E'                                       public.ledger_line(v_money, 0, ot.amount_halalas))\n'
  || E'      when ''loan_from_owner'' then jsonb_build_array(public.ledger_line(v_money, ot.amount_halalas, 0),\n'
  || E'                                               public.ledger_line(''financing.owner_loans'', 0, ot.amount_halalas))\n'
  || E'      when ''loan_repayment'' then jsonb_build_array(public.ledger_line(''financing.owner_loans'', ot.amount_halalas, 0),\n'
  || E'                                              public.ledger_line(v_money, 0, ot.amount_halalas))\n'
  || E'      when ''reimbursement'' then jsonb_build_array(\n'
  || E'          public.ledger_line(''expense.'' || ot.expense_category, ot.amount_halalas - ot.vat_halalas, 0),\n'
  || E'          public.ledger_line(''vat.input'', ot.vat_halalas, 0, null, null, ''expense'', ot.amount_halalas - ot.vat_halalas),\n'
  || E'          public.ledger_line(v_money, 0, ot.amount_halalas))\n'
  || E'      else jsonb_build_array(jsonb_build_object(''account_id'', ot.account_id, ''debit'', ot.amount_halalas, ''credit'', 0, ''memo'', left(ot.description, 200)),\n'
  || E'                             public.ledger_line(v_money, 0, ot.amount_halalas)) end;\n'
  || E'    v_date := ot.occurred_on; v_desc := ''Owner '' || replace(ot.kind, ''_'', '' '') || '': '' || ot.owner_name;\n'
  || E'  else\n    raise exception ''No posting rule for %''');

-- ================================================================ zero-cost stock is listed for review (never silently valued at 0)
select pg_temp.patch_function('public.ledger_inventory_valuation(uuid, date)'::regprocedure,
  E'when not opening_costed and opening_qty > 0 then ''opening_uncosted'' end',
  E'when unit_cost = 0 and closing_qty <> 0 then ''zero_cost''\n                           when not opening_costed and opening_qty > 0 then ''opening_uncosted'' end');
select pg_temp.patch_function('public.ledger_inventory_valuation(uuid, date)'::regprocedure,
  E'''uncosted_items'', (select count(*) from jsonb_array_elements(v_items) x where not (x->>''costed'')::boolean));',
  E'''uncosted_items'', (select count(*) from jsonb_array_elements(v_items) x where not (x->>''costed'')::boolean),\n'
  || E'    ''review_items'', (select count(*) from jsonb_array_elements(v_items) x where x->>''warning'' is not null));');

-- ================================================================ 3. history: every expense in the window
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
  -- Every expense of the window: drawer expenses as recorded, approved ones as approved, and expenses
  -- written before the approval workflow ("legacy") as legacy. Pending ones post when decided.
  perform public.ledger_enqueue(business_id, 'expense', id,
      case when shift_id is not null then 'recorded' when approval_status = 'approved' then 'approved' else 'legacy' end, date_key::date)
    from public.expenses where business_id = p_business and date_key::date >= p_from
      and (shift_id is not null or approval_status in ('approved', 'legacy'));
  perform public.ledger_enqueue(business_id, 'expense', id, 'rejected', coalesce(approved_at::date, date_key::date))
    from public.expenses where business_id = p_business and date_key::date >= p_from and approval_status = 'rejected'
      and shift_id is not null;
  perform public.ledger_enqueue(business_id, 'purchase', id, 'created', date_key::date)
    from public.purchases where business_id = p_business and date_key::date >= p_from;
  perform public.ledger_enqueue(business_id, 'supplier_payment', id, 'paid', business_date::date)
    from public.supplier_payments where business_id = p_business and business_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'settlement', id, 'recorded', coalesce(nullif(settlement_date, ''), business_date)::date)
    from public.settlement_reports where business_id = p_business and business_date::date >= p_from;
  perform public.ledger_enqueue(business_id, 'supplier_credit', id, 'recorded', credit_date)
    from public.supplier_credit_notes where business_id = p_business and credit_date >= p_from;
  perform public.ledger_enqueue(business_id, 'shift', id, 'closed', public.business_date_key(closed_at)::date)
    from public.shifts where business_id = p_business and status in ('closed', 'reviewed')
      and public.business_date_key(closed_at)::date >= p_from;
  select count(*) into v_after from public.posting_events where business_id = p_business;
  perform public.write_group_audit('LEDGER_HISTORY_QUEUED', 'Historical records queued for posting', p_business,
    jsonb_build_object('from', p_from, 'queued', v_after - v_before));
  return v_after - v_before;
end $$;

-- Every operational record of a window and what happened to it in the ledger. Nothing may be "not queued".
create or replace function public.ledger_cutoff_report(p_business uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission(p_business, 'finance.reports') then raise exception 'Financial report access required'; end if;
  return (
    with src as (
      select 'order' st, o.id, o.date_key::date d, o.total_halalas::bigint amount, o.order_number ref, null::text note
        from public.orders o where o.business_id = p_business and o.date_key::date between p_from and p_to
      union all select 'payment', p.id, p.business_date::date, p.amount_halalas, p.kind || ' ' || p.payment_method, null
        from public.payments p where p.business_id = p_business and p.kind <> 'sale' and p.business_date::date between p_from and p_to
      union all select 'refund', r.id, r.business_date::date, r.amount_halalas, r.refund_number, null
        from public.refunds r where r.business_id = p_business and r.status = 'approved' and r.business_date::date between p_from and p_to
      union all select 'expense', e.id, e.date_key::date, e.amount_halalas, left(e.description, 80),
          case when e.approval_status = 'pending' and e.shift_id is null then 'waiting for approval' end
        from public.expenses e where e.business_id = p_business and e.date_key::date between p_from and p_to
          and not (e.approval_status = 'rejected' and e.shift_id is null)
      union all select 'purchase', pu.id, pu.date_key::date, pu.total_halalas, pu.purchase_number, null
        from public.purchases pu where pu.business_id = p_business and pu.date_key::date between p_from and p_to
      union all select 'supplier_payment', sp.id, sp.business_date::date, sp.amount_halalas, sp.reference, null
        from public.supplier_payments sp where sp.business_id = p_business and sp.business_date::date between p_from and p_to
      union all select 'settlement', s.id, s.business_date::date, s.reported_net_halalas, s.reference, null
        from public.settlement_reports s where s.business_id = p_business and s.business_date::date between p_from and p_to
      union all select 'cash_movement', c.id, public.business_date_key(c.created_at)::date, c.amount_halalas, c.reason, null
        from public.cash_movements c where c.business_id = p_business and public.business_date_key(c.created_at)::date between p_from and p_to
      union all select 'supplier_credit', n.id, n.credit_date, n.amount_halalas, n.supplier_reference, null
        from public.supplier_credit_notes n where n.business_id = p_business and n.credit_date between p_from and p_to
    ), classified as (
      select src.*, coalesce((select string_agg(distinct e.status, ',') from public.posting_events e
                              where e.source_type = src.st and e.source_id = src.id), case when src.note is not null then 'waiting' else 'not_queued' end) status
      from src)
    select jsonb_build_object('from', p_from, 'to', p_to,
      'summary', (select coalesce(jsonb_agg(jsonb_build_object('source', st, 'status', status, 'records', n, 'amount', amt)
                   order by st, status), '[]') from (select st, status, count(*) n, sum(amount) amt from classified group by 1, 2) x),
      'not_queued', (select count(*) from classified where status = 'not_queued'),
      'missing', (select coalesce(jsonb_agg(jsonb_build_object('source', st, 'id', id, 'date', d, 'amount', amount, 'reference', ref)
                   order by d, st), '[]') from (select * from classified where status in ('not_queued', 'failed', 'blocked') limit 200) m)));
end $$;

-- ================================================================ 7. reconciliation items
alter table public.account_reconciliations
  add column if not exists explained_halalas bigint not null default 0,
  add column if not exists unexplained_halalas bigint;
update public.account_reconciliations set unexplained_halalas = -difference_halalas where unexplained_halalas is null;

create table public.reconciliation_items (
  id uuid primary key default gen_random_uuid(),
  reconciliation_id uuid not null references public.account_reconciliations(id),
  kind text not null check (kind in ('outstanding_settlement', 'deposit_in_transit', 'unpresented_payment', 'pending_correction')),
  amount_halalas bigint not null check (amount_halalas <> 0),
  payment_ids uuid[],
  journal_line_ids uuid[],
  journal_draft_id uuid references public.journal_drafts(id),
  evidence_reference text not null default '',
  note text not null default ''
);

-- Statement balance + explained items must equal the ledger balance. What remains is "unexplained" and
-- blocks the period close. Items are only accepted with system evidence; nothing is invented.
create or replace function public.ledger_reconcile_account_items(p_period uuid, p_account uuid, p_statement_balance bigint,
  p_items jsonb, p_explanation text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_period public.accounting_periods;
  v_account public.ledger_accounts;
  v_ledger bigint;
  v_item jsonb;
  v_amount bigint;
  v_sum bigint;
  v_explained bigint := 0;
  v_rec uuid;
  v_kind text;
begin
  select * into v_period from public.accounting_periods where id = p_period;
  if v_period.id is null then raise exception 'Unknown period'; end if;
  if v_period.status = 'closed' then raise exception 'That accounting period is closed'; end if;
  if not public.ledger_entity_can(v_period.legal_entity_id, 'finance.payment.reconcile') then
    raise exception 'Reconciliation permission required for this legal entity';
  end if;
  select * into v_account from public.ledger_accounts where id = p_account and legal_entity_id = v_period.legal_entity_id and reconcile;
  if v_account.id is null then raise exception 'That account is not reconciled'; end if;
  select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) into v_ledger
  from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
  where l.account_id = p_account and e.entry_date <= v_period.period_end;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then raise exception 'Items must be a list'; end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_kind := v_item->>'kind';
    v_amount := (v_item->>'amount_halalas')::bigint;
    if v_amount is null or v_amount = 0 then raise exception 'Every item needs an amount'; end if;
    if v_kind = 'outstanding_settlement' then
      -- Card / wallet payments taken on or before the period end whose settlement is dated after it.
      select coalesce(sum(case when p.direction = 'in' then p.amount_halalas else -p.amount_halalas end), 0) into v_sum
      from public.payments p
      where p.id in (select jsonb_array_elements_text(v_item->'payment_ids')::uuid)
        and p.status = 'completed' and p.business_date::date <= v_period.period_end
        and public.ledger_account_for(v_period.legal_entity_id, p.business_id, public.ledger_method_key(p.payment_method)) = p_account
        and not exists (select 1 from public.settlement_reports s
                        where s.business_id = p.business_id and s.business_date = p.business_date
                          and (s.payment_method = p.payment_method or (s.payment_method = 'card' and p.payment_method = 'visa'))
                          and coalesce(nullif(s.settlement_date, ''), s.business_date)::date <= v_period.period_end);
      if (select count(*) from jsonb_array_elements_text(coalesce(v_item->'payment_ids', '[]'))) = 0
         or v_sum <> v_amount
         or (select count(*) from jsonb_array_elements_text(v_item->'payment_ids')) <>
            (select count(*) from public.payments where id in (select jsonb_array_elements_text(v_item->'payment_ids')::uuid)) then
        raise exception 'Outstanding settlements must list the card payments (on or before the period end, settled later) that make up the amount';
      end if;
    elsif v_kind in ('deposit_in_transit', 'unpresented_payment') then
      select coalesce(sum(l.debit_halalas - l.credit_halalas), 0) into v_sum
      from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
      where l.id in (select jsonb_array_elements_text(v_item->'journal_line_ids')::uuid)
        and l.account_id = p_account and e.entry_date <= v_period.period_end
        and ((v_kind = 'deposit_in_transit' and l.debit_halalas > 0) or (v_kind = 'unpresented_payment' and l.credit_halalas > 0))
        and not exists (select 1 from public.statement_lines s where s.matched_line_id = l.id);
      if v_sum <> v_amount or (select count(*) from jsonb_array_elements_text(coalesce(v_item->'journal_line_ids', '[]'))) = 0 then
        raise exception 'Deposits in transit and unpresented payments must list their unmatched ledger lines';
      end if;
    elsif v_kind = 'pending_correction' then
      if not exists (select 1 from public.journal_drafts d where d.id = (v_item->>'journal_draft_id')::uuid
                     and d.legal_entity_id = v_period.legal_entity_id and d.status in ('submitted', 'posted')
                     and exists (select 1 from jsonb_array_elements(d.lines) x where (x->>'account_id')::uuid = p_account)) then
        raise exception 'A pending correction must point to a correcting journal on this account';
      end if;
      if length(trim(coalesce(v_item->>'evidence_reference', ''))) < 3 then raise exception 'A pending correction needs its evidence'; end if;
    else
      raise exception 'Unknown reconciliation item';
    end if;
    v_explained := v_explained + v_amount;
  end loop;
  -- Whatever the items do not explain needs a written explanation, and still blocks the period close.
  if v_ledger <> p_statement_balance + v_explained and length(trim(coalesce(p_explanation, ''))) < 5 then
    raise exception 'Explain the difference of % halalas', p_statement_balance + v_explained - v_ledger;
  end if;

  insert into public.account_reconciliations (period_id, account_id, statement_balance_halalas, ledger_balance_halalas,
    difference_halalas, explanation, prepared_by, explained_halalas, unexplained_halalas)
  values (p_period, p_account, p_statement_balance, v_ledger, p_statement_balance - v_ledger,
    coalesce(nullif(trim(p_explanation), ''), case when v_explained <> 0 then 'Explained by reconciliation items' end),
    auth.uid(), v_explained, v_ledger - (p_statement_balance + v_explained))
  on conflict (period_id, account_id) do update set statement_balance_halalas = excluded.statement_balance_halalas,
    ledger_balance_halalas = excluded.ledger_balance_halalas, difference_halalas = excluded.difference_halalas,
    explanation = excluded.explanation, prepared_by = excluded.prepared_by, prepared_at = now(),
    explained_halalas = excluded.explained_halalas, unexplained_halalas = excluded.unexplained_halalas
  returning id into v_rec;
  delete from public.reconciliation_items where reconciliation_id = v_rec;
  insert into public.reconciliation_items (reconciliation_id, kind, amount_halalas, payment_ids, journal_line_ids, journal_draft_id,
    evidence_reference, note)
  select v_rec, x->>'kind', (x->>'amount_halalas')::bigint,
    (select array_agg(v::uuid) from jsonb_array_elements_text(coalesce(x->'payment_ids', '[]')) v),
    (select array_agg(v::uuid) from jsonb_array_elements_text(coalesce(x->'journal_line_ids', '[]')) v),
    nullif(x->>'journal_draft_id', '')::uuid, coalesce(x->>'evidence_reference', ''), coalesce(x->>'note', '')
  from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) x;
  perform public.write_group_audit('ACCOUNT_RECONCILED', 'Account reconciled ' || v_account.code, null,
    jsonb_build_object('period_id', p_period, 'account_id', p_account, 'explained', v_explained,
      'unexplained', v_ledger - (p_statement_balance + v_explained)));
  return jsonb_build_object('ledger_balance', v_ledger, 'statement_balance', p_statement_balance, 'explained', v_explained,
    'unexplained', v_ledger - (p_statement_balance + v_explained));
end $$;

-- The earlier one-line reconciliation still works but explains nothing: any difference stays unexplained.
create or replace function public.ledger_reconcile_account(p_period uuid, p_account uuid, p_statement_balance bigint,
  p_explanation text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  return public.ledger_reconcile_account_items(p_period, p_account, p_statement_balance, '[]'::jsonb, p_explanation)
    || jsonb_build_object('difference', (select difference_halalas from public.account_reconciliations
                                          where period_id = p_period and account_id = p_account));
end $$;

-- Card payments still waiting for settlement at a date (to build outstanding-settlement items).
create or replace function public.ledger_unsettled_payments(p_period uuid, p_account uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_period public.accounting_periods;
begin
  select * into v_period from public.accounting_periods where id = p_period;
  if v_period.id is null or not public.ledger_entity_can(v_period.legal_entity_id, 'finance.payment.reconcile') then
    raise exception 'Reconciliation permission required for this legal entity';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('payment_id', p.id, 'business_date', p.business_date,
      'method', p.payment_method, 'amount', case when p.direction = 'in' then p.amount_halalas else -p.amount_halalas end,
      'reference', p.transaction_reference) order by p.business_date, p.created_at), '[]')
    from public.payments p join public.businesses b on b.id = p.business_id
    where b.legal_entity_id = v_period.legal_entity_id and p.status = 'completed'
      and p.business_date::date <= v_period.period_end and p.payment_method <> 'cash'
      and public.ledger_account_for(v_period.legal_entity_id, p.business_id, public.ledger_method_key(p.payment_method)) = p_account
      and p.business_date::date >= coalesce((select ledger_start_date from public.legal_entities where id = v_period.legal_entity_id), p.business_date::date)
      and not exists (select 1 from public.settlement_reports s
                      where s.business_id = p.business_id and s.business_date = p.business_date
                        and (s.payment_method = p.payment_method or (s.payment_method = 'card' and p.payment_method = 'visa'))
                        and coalesce(nullif(s.settlement_date, ''), s.business_date)::date <= v_period.period_end));
end $$;

-- ================================================================ checklist: unexplained differences and history
create or replace function public.ledger_period_checklist(p_period uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_p public.accounting_periods;
  v_biz uuid[];
  v_start date;
  v_checks jsonb := '[]';
  n bigint;
begin
  select * into v_p from public.accounting_periods where id = p_period;
  if v_p.id is null then raise exception 'Unknown period'; end if;
  if not public.ledger_entity_visible(v_p.legal_entity_id) then raise exception 'Financial report access required'; end if;
  select coalesce(array_agg(id), '{}') into v_biz from public.businesses where legal_entity_id = v_p.legal_entity_id;
  select ledger_start_date into v_start from public.legal_entities where id = v_p.legal_entity_id;

  select count(*) into n from public.accounting_periods
  where legal_entity_id = v_p.legal_entity_id and period_start < v_p.period_start and status <> 'closed';
  v_checks := v_checks || jsonb_build_object('code', 'previous_closed', 'ok', n = 0, 'count', n);
  select count(*) into n from public.posting_events
  where business_id = any(v_biz) and status in ('pending', 'failed', 'blocked') and event_date <= v_p.period_end;
  v_checks := v_checks || jsonb_build_object('code', 'posting_queue', 'ok', n = 0, 'count', n);
  -- Operational records of the period that never reached the queue (e.g. created before the migration).
  select coalesce(sum((public.ledger_cutoff_report(b, greatest(v_p.period_start, coalesce(v_start, v_p.period_start)), v_p.period_end)
                       ->>'not_queued')::bigint), 0) into n
  from unnest(v_biz) b where public.has_permission(b, 'finance.reports');
  v_checks := v_checks || jsonb_build_object('code', 'history_complete', 'ok', n = 0, 'count', n);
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
  select count(*) into n from public.owner_transactions
  where business_id = any(v_biz) and status = 'pending' and occurred_on <= v_p.period_end;
  v_checks := v_checks || jsonb_build_object('code', 'owner_transactions_decided', 'ok', n = 0, 'count', n);
  select count(*) into n from public.ledger_accounts a
  where a.legal_entity_id = v_p.legal_entity_id and a.reconcile
    and exists (select 1 from public.journal_lines l join public.journal_entries e on e.id = l.entry_id
                where l.account_id = a.id and e.entry_date <= v_p.period_end)
    and not exists (select 1 from public.account_reconciliations r where r.period_id = v_p.id and r.account_id = a.id);
  v_checks := v_checks || jsonb_build_object('code', 'accounts_reconciled', 'ok', n = 0, 'count', n);
  -- A reconciliation is complete only when nothing is unexplained (outstanding settlements with evidence are fine).
  select count(*) into n from public.account_reconciliations r
  where r.period_id = v_p.id and coalesce(r.unexplained_halalas, -r.difference_halalas) <> 0;
  v_checks := v_checks || jsonb_build_object('code', 'no_unexplained_differences', 'ok', n = 0, 'count', n);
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

-- ================================================================ 8. opening balance workbook
create table public.opening_balance_items (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  business_id uuid not null references public.businesses(id),
  category text not null check (category in ('cash_safe', 'bank', 'card_settlement_outstanding', 'customer_advance',
    'customer_debt', 'supplier_balance', 'inventory', 'equipment', 'accumulated_depreciation', 'vat_output_payable',
    'vat_input_recoverable', 'owner_capital', 'owner_loan', 'other')),
  amount_halalas bigint not null check (amount_halalas > 0),
  vat_declared_halalas bigint not null default 0 check (vat_declared_halalas >= 0),
  payment_method text,
  group_order_id uuid references public.group_orders(id),
  supplier_id uuid references public.suppliers(id),
  account_id uuid references public.ledger_accounts(id),
  side text check (side in ('debit', 'credit')),
  evidence_reference text not null check (length(trim(evidence_reference)) between 3 and 300),
  description text not null default '' check (length(description) <= 300),
  draft_id uuid references public.journal_drafts(id),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  check (category <> 'customer_advance' or (group_order_id is not null and vat_declared_halalas < amount_halalas)),
  check (category = 'customer_advance' or vat_declared_halalas = 0),
  check (category <> 'supplier_balance' or supplier_id is not null),
  check (category <> 'card_settlement_outstanding' or payment_method in ('mada', 'visa', 'card', 'apple_pay', 'mobile', 'other')),
  check (category <> 'other' or (account_id is not null and side is not null))
);

create or replace function public.ledger_opening_save_item(p_business uuid, p_category text, p_amount_halalas bigint,
  p_evidence text, p_description text default '', p_vat_declared bigint default 0, p_payment_method text default null,
  p_group_order uuid default null, p_supplier uuid default null, p_account uuid default null, p_side text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_entity uuid;
  v_id uuid;
begin
  if not public.has_permission(p_business, 'finance.journal.post') then raise exception 'Journal posting permission required'; end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  if v_entity is null then raise exception 'Link the business to its legal entity first'; end if;
  if exists (select 1 from public.journal_drafts where business_id = p_business and kind = 'opening' and status in ('submitted', 'posted')) then
    raise exception 'The opening balances of this business are already prepared; correct them with an adjustment';
  end if;
  if p_group_order is not null and not exists (select 1 from public.group_orders where id = p_group_order and business_id = p_business) then
    raise exception 'That order does not belong to this business';
  end if;
  if p_supplier is not null and not exists (select 1 from public.suppliers where id = p_supplier and business_id = p_business) then
    raise exception 'That supplier does not belong to this business';
  end if;
  if p_account is not null and not exists (select 1 from public.ledger_accounts where id = p_account and legal_entity_id = v_entity and active) then
    raise exception 'Unknown or inactive account for this legal entity';
  end if;
  insert into public.opening_balance_items (legal_entity_id, business_id, category, amount_halalas, vat_declared_halalas,
    payment_method, group_order_id, supplier_id, account_id, side, evidence_reference, description, created_by)
  values (v_entity, p_business, p_category, p_amount_halalas, coalesce(p_vat_declared, 0), p_payment_method, p_group_order,
    p_supplier, p_account, p_side, trim(coalesce(p_evidence, '')), coalesce(p_description, ''), auth.uid())
  returning id into v_id;
  perform public.write_group_audit('OPENING_ITEM_SAVED', 'Opening balance item added (' || p_category || ')', p_business,
    jsonb_build_object('item_id', v_id, 'amount', p_amount_halalas, 'evidence', p_evidence));
  return v_id;
end $$;

create or replace function public.ledger_opening_remove_item(p_item uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_item public.opening_balance_items;
begin
  select * into v_item from public.opening_balance_items where id = p_item for update;
  if v_item.id is null then raise exception 'Unknown item'; end if;
  if not public.has_permission(v_item.business_id, 'finance.journal.post') then raise exception 'Journal posting permission required'; end if;
  if v_item.draft_id is not null and exists (select 1 from public.journal_drafts where id = v_item.draft_id and status in ('submitted', 'posted')) then
    raise exception 'This item is part of a prepared opening journal';
  end if;
  delete from public.opening_balance_items where id = p_item;
  perform public.write_group_audit('OPENING_ITEM_REMOVED', 'Opening balance item removed (' || v_item.category || ')',
    v_item.business_id, jsonb_build_object('item_id', p_item, 'amount', v_item.amount_halalas));
end $$;

-- Lines of the opening journal built from the items; the difference goes to opening balance equity (3900).
create or replace function public.ledger_opening_lines(p_business uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_entity uuid;
  v_lines jsonb := '[]';
  v_net bigint := 0;
  v_adv_vat bigint;
  i public.opening_balance_items;
  v_acct uuid;
  v_debit bigint;
  v_credit bigint;
  v_line jsonb;
begin
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  select coalesce(sum(vat_declared_halalas), 0) into v_adv_vat from public.opening_balance_items
  where business_id = p_business and category = 'customer_advance';
  for i in select * from public.opening_balance_items where business_id = p_business order by created_at, id loop
    v_line := null;
    case i.category
    when 'cash_safe' then v_line := jsonb_build_object('key', 'cash.safe', 'debit', i.amount_halalas);
    when 'bank' then v_line := jsonb_build_object('key', 'bank.main', 'debit', i.amount_halalas);
    when 'card_settlement_outstanding' then
      v_line := jsonb_build_object('key', public.ledger_method_key(i.payment_method), 'debit', i.amount_halalas);
    when 'customer_debt' then
      v_line := jsonb_build_object('key', 'ar.customers', 'debit', i.amount_halalas, 'subledger_type',
        case when i.group_order_id is not null then 'group_order' end, 'subledger_id', i.group_order_id);
    when 'inventory' then v_line := jsonb_build_object('key', 'inventory.food', 'debit', i.amount_halalas);
    when 'equipment' then v_line := jsonb_build_object('key', 'fixed.equipment', 'debit', i.amount_halalas);
    when 'accumulated_depreciation' then v_line := jsonb_build_object('key', 'fixed.depreciation', 'credit', i.amount_halalas);
    when 'vat_input_recoverable' then v_line := jsonb_build_object('key', 'vat.input', 'debit', i.amount_halalas, 'tax_code', 'opening');
    when 'supplier_balance' then
      v_line := jsonb_build_object('key', 'ap.suppliers', 'credit', i.amount_halalas, 'subledger_type', 'supplier', 'subledger_id', i.supplier_id);
    when 'owner_capital' then v_line := jsonb_build_object('key', 'equity.capital', 'credit', i.amount_halalas);
    when 'owner_loan' then v_line := jsonb_build_object('key', 'financing.owner_loans', 'credit', i.amount_halalas);
    when 'customer_advance' then
      -- Advance held per order; its VAT was already declared, so completion will post only the rest.
      v_lines := v_lines || jsonb_build_object('key', 'deposits.customers', 'credit', i.amount_halalas - i.vat_declared_halalas,
        'subledger_type', 'group_order', 'subledger_id', i.group_order_id, 'memo', left(i.evidence_reference, 300));
      v_net := v_net - (i.amount_halalas - i.vat_declared_halalas);
      if i.vat_declared_halalas > 0 then
        v_lines := v_lines || jsonb_build_object('key', 'vat.output', 'credit', i.vat_declared_halalas, 'subledger_type', 'group_order',
          'subledger_id', i.group_order_id, 'tax_code', 'advance', 'vat_base', i.amount_halalas - i.vat_declared_halalas);
        v_net := v_net - i.vat_declared_halalas;
      end if;
    when 'vat_output_payable' then
      -- Total output VAT still owed at the cutoff; the part already carried on open advances is subtracted.
      if i.amount_halalas - v_adv_vat > 0 then
        v_line := jsonb_build_object('key', 'vat.output', 'credit', i.amount_halalas - v_adv_vat, 'tax_code', 'opening');
      elsif i.amount_halalas - v_adv_vat < 0 then
        v_line := jsonb_build_object('key', 'vat.output', 'debit', v_adv_vat - i.amount_halalas, 'tax_code', 'opening');
      end if;
      v_adv_vat := 0;
    when 'other' then
      v_line := jsonb_build_object('account_id', i.account_id,
        'debit', case when i.side = 'debit' then i.amount_halalas else 0 end,
        'credit', case when i.side = 'credit' then i.amount_halalas else 0 end);
    end case;
    if v_line is not null then
      v_line := v_line || jsonb_build_object('memo', left(i.evidence_reference, 300));
      v_lines := v_lines || v_line;
      v_net := v_net + coalesce((v_line->>'debit')::bigint, 0) - coalesce((v_line->>'credit')::bigint, 0);
    end if;
  end loop;
  -- Advance VAT with no VAT-payable item: the advance VAT is still owed (not yet paid to ZATCA).
  if v_net > 0 then
    v_lines := v_lines || jsonb_build_object('key', 'equity.opening', 'credit', v_net, 'memo', 'Opening balance equity');
  elsif v_net < 0 then
    v_lines := v_lines || jsonb_build_object('key', 'equity.opening', 'debit', -v_net, 'memo', 'Opening balance equity');
  end if;
  -- Resolve mapping keys to accounts (the draft keeps account ids, like every manual journal).
  select coalesce(jsonb_agg(case when x ? 'key' then (x - 'key') || jsonb_build_object('account_id',
           public.ledger_account_for(v_entity, p_business, x->>'key')) else x end), '[]') into v_lines
  from jsonb_array_elements(v_lines) x;
  return v_lines;
end $$;

create or replace function public.ledger_opening_preview(p_business uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_lines jsonb;
begin
  if not (public.has_permission(p_business, 'finance.journal.post') or public.has_permission(p_business, 'finance.reports')) then
    raise exception 'Financial report access required';
  end if;
  v_lines := public.ledger_opening_lines(p_business);
  return jsonb_build_object(
    'items', (select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at), '[]') from public.opening_balance_items i where i.business_id = p_business),
    'lines', (select coalesce(jsonb_agg(x || jsonb_build_object('code', a.code, 'name', a.name, 'name_ar', a.name_ar, 'name_ms', a.name_ms)), '[]')
              from jsonb_array_elements(v_lines) x left join public.ledger_accounts a on a.id = (x->>'account_id')::uuid),
    'missing_accounts', (select count(*) from jsonb_array_elements(v_lines) x where x->>'account_id' is null),
    'total_debit', (select coalesce(sum((x->>'debit')::bigint), 0) from jsonb_array_elements(v_lines) x),
    'total_credit', (select coalesce(sum((x->>'credit')::bigint), 0) from jsonb_array_elements(v_lines) x),
    'draft', (select to_jsonb(d) from public.journal_drafts d where d.business_id = p_business and d.kind = 'opening'
              and d.status in ('submitted', 'posted') limit 1));
end $$;

create or replace function public.ledger_opening_prepare(p_business uuid, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_lines jsonb;
  v_start date;
  v_draft uuid;
begin
  if not public.has_permission(p_business, 'finance.journal.post') then raise exception 'Journal posting permission required'; end if;
  if not exists (select 1 from public.opening_balance_items where business_id = p_business) then
    raise exception 'Add the verified opening balances first';
  end if;
  v_lines := public.ledger_opening_lines(p_business);
  if exists (select 1 from jsonb_array_elements(v_lines) x where x->>'account_id' is null) then
    raise exception 'An opening item has no account mapping yet';
  end if;
  select e.ledger_start_date into v_start from public.businesses b join public.legal_entities e on e.id = b.legal_entity_id
  where b.id = p_business;
  v_draft := public.ledger_prepare_journal(p_business, 'opening', v_start, 'Opening balances at the accounting cutoff',
    v_lines, p_idempotency_key,
    (select left(string_agg(distinct evidence_reference, '; '), 300) from public.opening_balance_items where business_id = p_business));
  update public.opening_balance_items set draft_id = v_draft where business_id = p_business;
  return v_draft;
end $$;

-- ================================================================ activation readiness, verification and switch-on
create or replace function public.ledger_activation_checklist(p_entity uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_le public.legal_entities;
  v_checks jsonb := '[]';
  v_review public.ledger_activation_reviews;
  n integer;
begin
  if not (public.ledger_entity_visible(p_entity) or public.has_group_permission('group.businesses')) then
    raise exception 'Financial report access required';
  end if;
  select * into v_le from public.legal_entities where id = p_entity;
  if v_le.id is null then raise exception 'Unknown legal entity'; end if;
  v_checks := v_checks || jsonb_build_object('code', 'legal_name', 'ok', length(trim(coalesce(v_le.legal_name_en, ''))) > 0
    and length(trim(coalesce(v_le.legal_name_ar, ''))) > 0);
  v_checks := v_checks || jsonb_build_object('code', 'commercial_registration', 'ok', coalesce(v_le.commercial_registration, '') ~ '^[0-9]{10}$');
  v_checks := v_checks || jsonb_build_object('code', 'vat_status', 'ok', v_le.vat_status <> 'unknown');
  v_checks := v_checks || jsonb_build_object('code', 'vat_number', 'ok', v_le.vat_status not in ('registered', 'group_registered')
    or coalesce(v_le.vat_number, '') ~ '^3[0-9]{13}3$');
  v_checks := v_checks || jsonb_build_object('code', 'vat_return_period', 'ok', v_le.vat_status not in ('registered', 'group_registered')
    or v_le.vat_return_period is not null);
  v_checks := v_checks || jsonb_build_object('code', 'businesses_linked', 'ok',
    exists (select 1 from public.businesses where legal_entity_id = p_entity and active));
  v_checks := v_checks || jsonb_build_object('code', 'cutoff_date', 'ok', v_le.ledger_start_date is not null);
  select count(*) into n from public.businesses b where b.legal_entity_id = p_entity and b.active
    and not exists (select 1 from public.journal_drafts d where d.business_id = b.id and d.kind = 'opening' and d.status = 'posted');
  v_checks := v_checks || jsonb_build_object('code', 'opening_balances_posted', 'ok', n = 0, 'count', n);
  select count(*) into n from public.businesses b where b.legal_entity_id = p_entity and b.active
    and not exists (select 1 from public.finance_settings f where f.business_id = b.id);
  v_checks := v_checks || jsonb_build_object('code', 'expense_limits', 'ok', n = 0, 'count', n);
  select count(*) into n from public.businesses b where b.legal_entity_id = p_entity and b.active
    and not exists (select 1 from public.business_memberships m join public.role_permissions rp on rp.role_id = m.role_id
                    where m.active and (m.business_id = b.id or m.business_id is null) and rp.permission_code = 'finance.journal.post'
                      and m.user_id not in (select user_id from public.business_memberships m2 join public.roles r on r.id = m2.role_id
                                            where m2.active and r.code in ('group_owner', 'super_admin')));
  v_checks := v_checks || jsonb_build_object('code', 'accountant_assigned', 'ok', n = 0, 'count', n);
  v_checks := v_checks || jsonb_build_object('code', 'admin_mfa_required', 'ok',
    coalesce((select require_admin_mfa from public.group_settings where id = 'group'), false));
  select * into v_review from public.ledger_activation_reviews where legal_entity_id = p_entity order by verified_at desc limit 1;
  v_checks := v_checks || jsonb_build_object('code', 'accountant_verified', 'ok', v_review.id is not null,
    'by', v_review.verified_by, 'at', v_review.verified_at);
  return jsonb_build_object('legal_entity_id', p_entity, 'active', v_le.ledger_active, 'activated_at', v_le.ledger_activated_at,
    'checks', v_checks,
    'ready_for_review', not exists (select 1 from jsonb_array_elements(v_checks) c
                                    where c->>'code' <> 'accountant_verified' and not (c->>'ok')::boolean),
    'ready', not exists (select 1 from jsonb_array_elements(v_checks) c where not (c->>'ok')::boolean));
end $$;

-- The accountant confirms the configuration and opening balances (needs adjustment approval for the entity).
create or replace function public.ledger_verify_activation(p_entity uuid, p_note text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_check jsonb;
  v_id uuid;
begin
  if not public.ledger_entity_can(p_entity, 'finance.adjustment.approve') then
    raise exception 'Adjustment approval permission required for this legal entity';
  end if;
  v_check := public.ledger_activation_checklist(p_entity);
  if not (v_check->>'ready_for_review')::boolean then
    raise exception 'Complete the setup first: %', (select string_agg(c->>'code', ', ') from jsonb_array_elements(v_check->'checks') c
      where c->>'code' <> 'accountant_verified' and not (c->>'ok')::boolean);
  end if;
  insert into public.ledger_activation_reviews (legal_entity_id, verified_by, checklist, note)
  values (p_entity, auth.uid(), v_check, trim(coalesce(p_note, ''))) returning id into v_id;
  perform public.write_group_audit('LEDGER_SETUP_VERIFIED', 'Accounting setup verified by the accountant', null,
    jsonb_build_object('legal_entity_id', p_entity, 'review_id', v_id));
  return v_id;
end $$;

-- The owner switches live posting on: everything checked, accountant verified, a different person, MFA.
-- Records since the cutoff are queued, and events waiting for activation are posted.
create or replace function public.ledger_activate_entity(p_entity uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_check jsonb;
  v_le public.legal_entities;
  v_review public.ledger_activation_reviews;
  v_queued integer := 0;
  b record;
begin
  if not public.has_group_permission('group.businesses') then raise exception 'Group administration permission required'; end if;
  if public.current_aal() <> 'aal2' then raise exception 'Sign in with your authenticator app before activating the ledger'; end if;
  select * into v_le from public.legal_entities where id = p_entity for update;
  if v_le.ledger_active then return jsonb_build_object('active', true); end if;
  v_check := public.ledger_activation_checklist(p_entity);
  if not (v_check->>'ready')::boolean then
    raise exception 'The ledger cannot be activated yet: %', (select string_agg(c->>'code', ', ')
      from jsonb_array_elements(v_check->'checks') c where not (c->>'ok')::boolean);
  end if;
  select * into v_review from public.ledger_activation_reviews where legal_entity_id = p_entity order by verified_at desc limit 1;
  if v_review.verified_by = auth.uid() then raise exception 'Activation needs a different person from the accountant who verified the setup'; end if;
  perform set_config('kakyah.ledger_activation', 'on', true);
  update public.legal_entities set ledger_active = true, ledger_activated_by = auth.uid(), ledger_activated_at = now(),
    updated_at = public.now_ms() where id = p_entity;
  perform set_config('kakyah.ledger_activation', '', true);
  for b in select id from public.businesses where legal_entity_id = p_entity and active loop
    v_queued := v_queued + public.ledger_enqueue_history(b.id, v_le.ledger_start_date);
    perform public.ledger_retry_events(b.id);
  end loop;
  perform public.write_group_audit('LEDGER_ACTIVATED', 'Live accounting activated for ' || v_le.name, null,
    jsonb_build_object('legal_entity_id', p_entity, 'review_id', v_review.id, 'queued', v_queued));
  return jsonb_build_object('active', true, 'queued', v_queued);
end $$;

-- ================================================================ RLS and grants
alter table public.ledger_activation_reviews enable row level security;
alter table public.supplier_credit_notes enable row level security;
alter table public.owner_transactions enable row level security;
alter table public.reconciliation_items enable row level security;
alter table public.opening_balance_items enable row level security;
revoke all on public.ledger_activation_reviews, public.supplier_credit_notes, public.owner_transactions,
  public.reconciliation_items, public.opening_balance_items from public, anon, authenticated;
create policy ledger_activation_reviews_read on public.ledger_activation_reviews for select to authenticated
  using (public.ledger_entity_visible(legal_entity_id));
create policy supplier_credit_notes_read on public.supplier_credit_notes for select to authenticated
  using (public.has_permission(business_id, 'finance.reports') or public.has_permission(business_id, 'finance.expense.record')
         or public.has_permission(business_id, 'restaurant.inventory.manage'));
create policy owner_transactions_read on public.owner_transactions for select to authenticated
  using (public.has_permission(business_id, 'finance.journal.post') or public.has_permission(business_id, 'finance.adjustment.approve')
         or public.has_permission(business_id, 'finance.reports'));
create policy reconciliation_items_read on public.reconciliation_items for select to authenticated
  using (exists (select 1 from public.account_reconciliations r join public.accounting_periods p on p.id = r.period_id
                 where r.id = reconciliation_id and public.ledger_entity_visible(p.legal_entity_id)));
create policy opening_balance_items_read on public.opening_balance_items for select to authenticated
  using (public.has_permission(business_id, 'finance.journal.post') or public.has_permission(business_id, 'finance.reports')
         or public.has_permission(business_id, 'finance.adjustment.approve'));
grant select on public.ledger_activation_reviews, public.supplier_credit_notes, public.owner_transactions,
  public.reconciliation_items, public.opening_balance_items to authenticated;

revoke all on function public.guard_ledger_activation(), public.pay_supplier_from_drawer(uuid, integer, text, text),
  public.record_supplier_credit_note(uuid, uuid, date, integer, integer, text, text, text),
  public.record_owner_transaction(uuid, text, text, bigint, text, date, text, text, text, bigint, text, uuid, text),
  public.decide_owner_transaction(uuid, boolean, text), public.ledger_capture_phase3c(),
  public.ledger_cutoff_report(uuid, date, date), public.ledger_reconcile_account_items(uuid, uuid, bigint, jsonb, text),
  public.ledger_unsettled_payments(uuid, uuid), public.ledger_opening_save_item(uuid, text, bigint, text, text, bigint, text, uuid, uuid, uuid, text),
  public.ledger_opening_remove_item(uuid), public.ledger_opening_lines(uuid), public.ledger_opening_preview(uuid),
  public.ledger_opening_prepare(uuid, text), public.ledger_activation_checklist(uuid), public.ledger_verify_activation(uuid, text),
  public.ledger_activate_entity(uuid)
  from public, anon, authenticated;
grant execute on function public.pay_supplier_from_drawer(uuid, integer, text, text),
  public.record_supplier_credit_note(uuid, uuid, date, integer, integer, text, text, text),
  public.record_owner_transaction(uuid, text, text, bigint, text, date, text, text, text, bigint, text, uuid, text),
  public.decide_owner_transaction(uuid, boolean, text), public.ledger_cutoff_report(uuid, date, date),
  public.ledger_reconcile_account_items(uuid, uuid, bigint, jsonb, text), public.ledger_unsettled_payments(uuid, uuid),
  public.ledger_opening_save_item(uuid, text, bigint, text, text, bigint, text, uuid, uuid, uuid, text),
  public.ledger_opening_remove_item(uuid), public.ledger_opening_preview(uuid), public.ledger_opening_prepare(uuid, text),
  public.ledger_activation_checklist(uuid), public.ledger_verify_activation(uuid, text), public.ledger_activate_entity(uuid)
  to authenticated;

-- ================================================================ credit notes reduce what is still owed on a purchase
select pg_temp.patch_function('public.supplier_payment_internal(uuid, integer, text, text, text, public.profiles)'::regprocedure,
  E'  v_paid integer;\n',
  E'  v_paid integer;\n  v_credited integer;\n');
select pg_temp.patch_function('public.supplier_payment_internal(uuid, integer, text, text, text, public.profiles)'::regprocedure,
  E'  if p_amount_halalas > v_purchase.total_halalas - v_purchase.paid_halalas then\n    raise exception ''Payment is more than the supplier balance (% halalas)'', v_purchase.total_halalas - v_purchase.paid_halalas;',
  E'  v_credited := (select coalesce(sum(amount_halalas), 0) from public.supplier_credit_notes where purchase_id = v_purchase.id);\n'
  || E'  if p_amount_halalas > v_purchase.total_halalas - v_purchase.paid_halalas - v_credited then\n'
  || E'    raise exception ''Payment is more than the supplier balance (% halalas)'', greatest(v_purchase.total_halalas - v_purchase.paid_halalas - v_credited, 0);');
select pg_temp.patch_function('public.supplier_payment_internal(uuid, integer, text, text, text, public.profiles)'::regprocedure,
  E'payment_status = case when v_paid >= total_halalas then',
  E'payment_status = case when v_paid + v_credited >= total_halalas then');
select pg_temp.patch_function('public.supplier_balances()'::regprocedure,
  E'         coalesce(sum(p.total_halalas - p.paid_halalas), 0)::integer',
  E'         (coalesce(sum(p.total_halalas - p.paid_halalas), 0)\n'
  || E'          - (select coalesce(sum(n.amount_halalas), 0) from public.supplier_credit_notes n where n.supplier_id = s.id))::integer');

-- The finance workspace shows whether live posting is on.
select pg_temp.patch_function('public.ledger_my_entities()'::regprocedure,
  E'''ledger_start_date'', e.ledger_start_date,',
  E'''ledger_start_date'', e.ledger_start_date, ''ledger_active'', e.ledger_active,');
