-- Phase 3B (1 of 3): general ledger core.
-- Additive only: new tables, columns, functions and policies. No existing business row is changed.
-- Nothing posts until a legal entity is linked to a business AND that entity has an accounting
-- cutoff date (ledger_start_date). Until then every money event waits in the posting queue as
-- "blocked" with the reason, so live accounting is never activated by this migration.

-- ============================================================================ legal entity settings
alter table public.legal_entities
  add column if not exists vat_status text not null default 'unknown'
    check (vat_status in ('unknown', 'not_registered', 'registered', 'group_registered')),
  add column if not exists vat_return_period text check (vat_return_period in ('monthly', 'quarterly')),
  add column if not exists ledger_start_date date,
  add column if not exists base_currency text not null default 'SAR' check (base_currency = 'SAR');

comment on column public.legal_entities.ledger_start_date is
  'Accounting cutoff: first day the ledger records. Set by the owner; cannot change once entries exist.';

-- ============================================================================ chart of accounts template
create table public.account_templates (
  code text primary key check (code ~ '^\d{4}$'),
  name text not null,
  name_ar text not null,
  name_ms text not null,
  class text not null check (class in ('asset', 'liability', 'equity', 'revenue', 'expense')),
  subclass text not null check (subclass in ('cash', 'current_asset', 'noncurrent_asset', 'current_liability',
    'noncurrent_liability', 'equity', 'revenue', 'contra_revenue', 'other_income', 'cost_of_sales', 'operating_expense')),
  normal_balance text not null check (normal_balance in ('debit', 'credit')),
  cash_flow_section text check (cash_flow_section in ('operating', 'investing', 'financing')),
  reconcile boolean not null default false,
  mapping_keys text[] not null default '{}',
  sort_order integer not null default 0
);
alter table public.account_templates enable row level security;
revoke all on public.account_templates from public, anon, authenticated;
create policy account_templates_read on public.account_templates for select to authenticated using (true);
grant select on public.account_templates to authenticated;

insert into public.account_templates (code, name, name_ar, name_ms, class, subclass, normal_balance, cash_flow_section, reconcile, mapping_keys) values
  ('1110', 'Cash in drawers', 'النقد في الأدراج', 'Tunai dalam laci', 'asset', 'cash', 'debit', null, true, '{cash.drawer}'),
  ('1120', 'Cash in safe', 'النقد في الخزنة', 'Tunai dalam peti besi', 'asset', 'cash', 'debit', null, true, '{cash.safe}'),
  ('1130', 'Cash in transit to bank', 'نقد في الطريق إلى البنك', 'Tunai dalam transit ke bank', 'asset', 'cash', 'debit', null, true, '{cash.transit}'),
  ('1150', 'Bank — main account', 'البنك — الحساب الرئيسي', 'Bank — akaun utama', 'asset', 'cash', 'debit', null, true, '{bank.main}'),
  ('1210', 'Card clearing — mada', 'تسوية بطاقات مدى', 'Penjelasan kad mada', 'asset', 'current_asset', 'debit', 'operating', true, '{clearing.mada}'),
  ('1211', 'Card clearing — Visa / Mastercard', 'تسوية بطاقات فيزا وماستركارد', 'Penjelasan kad Visa / Mastercard', 'asset', 'current_asset', 'debit', 'operating', true, '{clearing.card}'),
  ('1212', 'Clearing — Apple Pay and wallets', 'تسوية آبل باي والمحافظ', 'Penjelasan Apple Pay dan dompet', 'asset', 'current_asset', 'debit', 'operating', true, '{clearing.mobile}'),
  ('1213', 'Clearing — other electronic payments', 'تسوية مدفوعات إلكترونية أخرى', 'Penjelasan pembayaran elektronik lain', 'asset', 'current_asset', 'debit', 'operating', true, '{clearing.other}'),
  ('1220', 'Bank transfers to identify', 'تحويلات بنكية قيد التحديد', 'Pindahan bank untuk dikenal pasti', 'asset', 'current_asset', 'debit', 'operating', true, '{clearing.transfer}'),
  ('1230', 'Accounts receivable — customers', 'ذمم مدينة — العملاء', 'Akaun belum terima — pelanggan', 'asset', 'current_asset', 'debit', 'operating', false, '{ar.customers}'),
  ('1240', 'Staff advances and shortages', 'سلف وعجز الموظفين', 'Pendahuluan dan kekurangan kakitangan', 'asset', 'current_asset', 'debit', 'operating', false, '{ar.staff}'),
  ('1250', 'Due from related businesses', 'مستحق من أعمال ذات علاقة', 'Terhutang daripada perniagaan berkaitan', 'asset', 'current_asset', 'debit', 'operating', false, '{ic.due_from}'),
  ('1310', 'Inventory — food and beverage', 'المخزون — الأغذية والمشروبات', 'Inventori — makanan dan minuman', 'asset', 'current_asset', 'debit', 'operating', false, '{inventory.food}'),
  ('1320', 'Inventory — packaging', 'المخزون — مواد التغليف', 'Inventori — pembungkusan', 'asset', 'current_asset', 'debit', 'operating', false, '{inventory.packaging}'),
  ('1330', 'Inventory — laundry supplies', 'المخزون — مستلزمات المغسلة', 'Inventori — bekalan dobi', 'asset', 'current_asset', 'debit', 'operating', false, '{inventory.laundry}'),
  ('1410', 'Input VAT recoverable', 'ضريبة القيمة المضافة على المدخلات', 'VAT input boleh dituntut', 'asset', 'current_asset', 'debit', 'operating', false, '{vat.input}'),
  ('1420', 'Prepaid expenses', 'مصروفات مدفوعة مقدماً', 'Perbelanjaan prabayar', 'asset', 'current_asset', 'debit', 'operating', false, '{asset.prepaid}'),
  ('1510', 'Equipment and furniture', 'المعدات والأثاث', 'Peralatan dan perabot', 'asset', 'noncurrent_asset', 'debit', 'investing', false, '{fixed.equipment}'),
  ('1590', 'Accumulated depreciation', 'مجمع الإهلاك', 'Susut nilai terkumpul', 'asset', 'noncurrent_asset', 'credit', 'investing', false, '{fixed.depreciation}'),
  ('2110', 'Accounts payable — suppliers', 'ذمم دائنة — الموردون', 'Akaun belum bayar — pembekal', 'liability', 'current_liability', 'credit', 'operating', false, '{ap.suppliers}'),
  ('2120', 'Accrued expenses', 'مصروفات مستحقة', 'Perbelanjaan terakru', 'liability', 'current_liability', 'credit', 'operating', false, '{liability.accrued}'),
  ('2210', 'Salaries payable', 'رواتب مستحقة', 'Gaji belum bayar', 'liability', 'current_liability', 'credit', 'operating', false, '{payroll.payable}'),
  ('2310', 'Output VAT payable', 'ضريبة القيمة المضافة على المخرجات', 'VAT output perlu dibayar', 'liability', 'current_liability', 'credit', 'operating', false, '{vat.output}'),
  ('2320', 'VAT settlement', 'تسوية ضريبة القيمة المضافة', 'Penyelesaian VAT', 'liability', 'current_liability', 'credit', 'operating', false, '{vat.settlement}'),
  ('2410', 'Customer advances', 'دفعات مقدمة من العملاء', 'Pendahuluan pelanggan', 'liability', 'current_liability', 'credit', 'operating', false, '{deposits.customers}'),
  ('2420', 'Refunds payable', 'مبالغ مستردة مستحقة الدفع', 'Bayaran balik belum bayar', 'liability', 'current_liability', 'credit', 'operating', false, '{refunds.payable}'),
  ('2440', 'Refundable security deposits held', 'تأمينات مستردة محتفظ بها', 'Deposit sekuriti boleh dikembalikan', 'liability', 'current_liability', 'credit', 'operating', false, '{deposits.security}'),
  ('2510', 'Profit distributions payable', 'توزيعات أرباح مستحقة', 'Agihan keuntungan belum bayar', 'liability', 'current_liability', 'credit', 'financing', false, '{distributions.payable}'),
  ('2520', 'Due to related businesses', 'مستحق لأعمال ذات علاقة', 'Terhutang kepada perniagaan berkaitan', 'liability', 'current_liability', 'credit', 'operating', false, '{ic.due_to}'),
  ('2610', 'Loans and financing', 'قروض وتمويل', 'Pinjaman dan pembiayaan', 'liability', 'noncurrent_liability', 'credit', 'financing', false, '{financing.loans}'),
  ('2620', 'Lease liabilities', 'التزامات الإيجار', 'Liabiliti pajakan', 'liability', 'noncurrent_liability', 'credit', 'financing', false, '{financing.leases}'),
  ('3100', 'Owner''s capital', 'رأس مال المالك', 'Modal pemilik', 'equity', 'equity', 'credit', 'financing', false, '{equity.capital}'),
  ('3200', 'Owner''s drawings', 'مسحوبات المالك', 'Pengeluaran pemilik', 'equity', 'equity', 'debit', 'financing', false, '{equity.drawings}'),
  ('3300', 'Retained earnings', 'أرباح مبقاة', 'Pendapatan tertahan', 'equity', 'equity', 'credit', 'financing', false, '{equity.retained}'),
  ('3900', 'Opening balance equity', 'حقوق ملكية الأرصدة الافتتاحية', 'Ekuiti baki pembukaan', 'equity', 'equity', 'credit', 'financing', false, '{equity.opening}'),
  ('4110', 'Restaurant sales — counter', 'مبيعات المطعم — الكاونتر', 'Jualan restoran — kaunter', 'revenue', 'revenue', 'credit', 'operating', false, '{sales.pos}'),
  ('4120', 'Restaurant sales — group / Umrah orders', 'مبيعات المطعم — طلبات المجموعات والعمرة', 'Jualan restoran — tempahan kumpulan / Umrah', 'revenue', 'revenue', 'credit', 'operating', false, '{sales.group}'),
  ('4130', 'Restaurant sales — buffet', 'مبيعات المطعم — البوفيه', 'Jualan restoran — bufet', 'revenue', 'revenue', 'credit', 'operating', false, '{sales.buffet}'),
  ('4180', 'Sales returns and refunds', 'مردودات ومستردات المبيعات', 'Pulangan dan bayaran balik jualan', 'revenue', 'contra_revenue', 'debit', 'operating', false, '{sales.returns}'),
  ('4210', 'Catering revenue', 'إيرادات التموين', 'Hasil katering', 'revenue', 'revenue', 'credit', 'operating', false, '{sales.catering}'),
  ('4310', 'Laundry revenue', 'إيرادات المغسلة', 'Hasil dobi', 'revenue', 'revenue', 'credit', 'operating', false, '{sales.laundry}'),
  ('4910', 'Cash over', 'زيادة النقدية', 'Lebihan tunai', 'revenue', 'other_income', 'credit', 'operating', false, '{cash.over}'),
  ('4920', 'Other income', 'إيرادات أخرى', 'Pendapatan lain', 'revenue', 'other_income', 'credit', 'operating', false, '{income.other}'),
  ('5110', 'Cost of food and beverage sold', 'تكلفة الأغذية والمشروبات المباعة', 'Kos makanan dan minuman dijual', 'expense', 'cost_of_sales', 'debit', 'operating', false, '{cogs.food,expense.ingredients}'),
  ('5120', 'Packaging used', 'مواد التغليف المستخدمة', 'Pembungkusan digunakan', 'expense', 'cost_of_sales', 'debit', 'operating', false, '{cogs.packaging,expense.packaging}'),
  ('5130', 'Stock waste and spoilage', 'هدر وتلف المخزون', 'Pembaziran dan kerosakan stok', 'expense', 'cost_of_sales', 'debit', 'operating', false, '{cogs.waste}'),
  ('5140', 'Stock count differences', 'فروقات جرد المخزون', 'Perbezaan kiraan stok', 'expense', 'cost_of_sales', 'debit', 'operating', false, '{cogs.count_difference}'),
  ('6110', 'Salaries and wages', 'الرواتب والأجور', 'Gaji dan upah', 'expense', 'operating_expense', 'debit', 'operating', false, '{payroll.expense,expense.salary}'),
  ('6120', 'Staff housing, visas and government fees', 'سكن الموظفين والتأشيرات والرسوم الحكومية', 'Penginapan, visa dan yuran kerajaan kakitangan', 'expense', 'operating_expense', 'debit', 'operating', false, '{}'),
  ('6130', 'Staff meals', 'وجبات الموظفين', 'Makanan kakitangan', 'expense', 'operating_expense', 'debit', 'operating', false, '{}'),
  ('6210', 'Rent', 'الإيجار', 'Sewa', 'expense', 'operating_expense', 'debit', 'operating', false, '{expense.rent}'),
  ('6220', 'Electricity, water and gas', 'الكهرباء والماء والغاز', 'Elektrik, air dan gas', 'expense', 'operating_expense', 'debit', 'operating', false, '{expense.electricity,expense.gas}'),
  ('6230', 'Telephone and internet', 'الهاتف والإنترنت', 'Telefon dan internet', 'expense', 'operating_expense', 'debit', 'operating', false, '{}'),
  ('6310', 'Maintenance and repairs', 'الصيانة والإصلاحات', 'Penyelenggaraan dan pembaikan', 'expense', 'operating_expense', 'debit', 'operating', false, '{expense.maintenance}'),
  ('6320', 'Cleaning supplies', 'مواد التنظيف', 'Bekalan pembersihan', 'expense', 'operating_expense', 'debit', 'operating', false, '{expense.cleaning}'),
  ('6410', 'Card and payment fees', 'رسوم البطاقات والمدفوعات', 'Caj kad dan pembayaran', 'expense', 'operating_expense', 'debit', 'operating', false, '{fees.card}'),
  ('6420', 'Bank charges', 'الرسوم البنكية', 'Caj bank', 'expense', 'operating_expense', 'debit', 'operating', false, '{fees.bank}'),
  ('6510', 'Marketing', 'التسويق', 'Pemasaran', 'expense', 'operating_expense', 'debit', 'operating', false, '{}'),
  ('6610', 'Transport and delivery', 'النقل والتوصيل', 'Pengangkutan dan penghantaran', 'expense', 'operating_expense', 'debit', 'operating', false, '{expense.transport}'),
  ('6710', 'Licences and government fees', 'التراخيص والرسوم الحكومية', 'Lesen dan yuran kerajaan', 'expense', 'operating_expense', 'debit', 'operating', false, '{}'),
  ('6810', 'Professional fees', 'الأتعاب المهنية', 'Yuran profesional', 'expense', 'operating_expense', 'debit', 'operating', false, '{}'),
  ('6910', 'Cash short', 'عجز النقدية', 'Kekurangan tunai', 'expense', 'operating_expense', 'debit', 'operating', false, '{cash.short}'),
  ('6920', 'Expenses under review', 'مصروفات قيد المراجعة', 'Perbelanjaan dalam semakan', 'expense', 'operating_expense', 'debit', 'operating', false, '{expenses.review}'),
  ('6990', 'Other expenses', 'مصروفات أخرى', 'Perbelanjaan lain', 'expense', 'operating_expense', 'debit', 'operating', false, '{expense.other}'),
  ('6995', 'Depreciation', 'الإهلاك', 'Susut nilai', 'expense', 'operating_expense', 'debit', 'investing', false, '{depreciation.expense}');
update public.account_templates set sort_order = code::int;

-- ============================================================================ ledger accounts per legal entity
create table public.ledger_accounts (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  code text not null check (code ~ '^\d{4}$'),
  name text not null check (length(name) between 1 and 160),
  name_ar text check (length(name_ar) <= 160),
  name_ms text check (length(name_ms) <= 160),
  class text not null check (class in ('asset', 'liability', 'equity', 'revenue', 'expense')),
  subclass text not null,
  normal_balance text not null check (normal_balance in ('debit', 'credit')),
  cash_flow_section text check (cash_flow_section in ('operating', 'investing', 'financing')),
  reconcile boolean not null default false,
  active boolean not null default true,
  created_at bigint not null default public.now_ms(),
  unique (legal_entity_id, code),
  unique (id, legal_entity_id)
);
create table public.account_mappings (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  business_id uuid references public.businesses(id),
  mapping_key text not null check (mapping_key ~ '^[a-z_]+(\.[a-z_]+)+$'),
  account_id uuid not null,
  foreign key (account_id, legal_entity_id) references public.ledger_accounts(id, legal_entity_id)
);
create unique index account_mappings_key on public.account_mappings
  (legal_entity_id, coalesce(business_id, '00000000-0000-0000-0000-000000000000'::uuid), mapping_key);

-- A new legal entity gets its own copy of the chart and the default mappings.
create or replace function public.ledger_seed_entity(p_entity uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.ledger_accounts (legal_entity_id, code, name, name_ar, name_ms, class, subclass,
    normal_balance, cash_flow_section, reconcile)
  select p_entity, code, name, name_ar, name_ms, class, subclass, normal_balance, cash_flow_section, reconcile
  from public.account_templates
  on conflict (legal_entity_id, code) do nothing;
  insert into public.account_mappings (legal_entity_id, business_id, mapping_key, account_id)
  select p_entity, null, k, a.id
  from public.account_templates t
  cross join lateral unnest(t.mapping_keys) k
  join public.ledger_accounts a on a.legal_entity_id = p_entity and a.code = t.code
  on conflict do nothing;
end $$;

create or replace function public.ledger_on_entity_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.ledger_seed_entity(new.id);
  return new;
end $$;
create trigger legal_entities_seed_ledger after insert on public.legal_entities
  for each row execute function public.ledger_on_entity_insert();
do $$ begin perform public.ledger_seed_entity(id) from public.legal_entities; end $$;

-- ============================================================================ periods
create table public.accounting_periods (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  period_start date not null check (extract(day from period_start) = 1),
  period_end date not null,
  status text not null default 'open' check (status in ('open', 'closed')),
  closed_by uuid references auth.users(id),
  closed_at timestamptz,
  close_summary jsonb,
  unique (legal_entity_id, period_start),
  check (period_end = (period_start + interval '1 month' - interval '1 day')::date)
);
create table public.period_reopen_requests (
  id uuid primary key default gen_random_uuid(),
  period_id uuid not null references public.accounting_periods(id),
  reason text not null check (length(trim(reason)) between 5 and 500),
  requested_by uuid not null references auth.users(id),
  requested_at timestamptz not null default now(),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  decision_note text,
  check (decided_by is null or decided_by <> requested_by)
);

-- ============================================================================ journal
create table public.journal_counters (
  legal_entity_id uuid not null references public.legal_entities(id),
  year integer not null,
  last_number integer not null default 0,
  primary key (legal_entity_id, year)
);

create table public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  business_id uuid not null references public.businesses(id),
  branch_id uuid references public.branches(id),
  entry_number text not null,
  entry_date date not null,
  source_date date,
  period_id uuid not null references public.accounting_periods(id),
  kind text not null check (kind in ('automatic', 'manual', 'opening', 'reversal', 'adjustment', 'cogs', 'distribution')),
  source_type text,
  source_id uuid,
  source_event text,
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  description text not null default '' check (length(description) <= 500),
  reverses_entry_id uuid unique references public.journal_entries(id),
  draft_id uuid,
  prepared_by uuid references auth.users(id),
  approved_by uuid references auth.users(id),
  total_halalas bigint not null check (total_halalas > 0),
  posted_at timestamptz not null default now(),
  unique (legal_entity_id, entry_number),
  unique (id, legal_entity_id)
);
create index journal_entries_lookup on public.journal_entries (legal_entity_id, entry_date);
create index journal_entries_source on public.journal_entries (source_type, source_id);

create table public.journal_lines (
  id uuid primary key default gen_random_uuid(),
  entry_id uuid not null,
  legal_entity_id uuid not null,
  line_no integer not null check (line_no > 0),
  account_id uuid not null,
  debit_halalas bigint not null default 0 check (debit_halalas >= 0),
  credit_halalas bigint not null default 0 check (credit_halalas >= 0),
  business_id uuid not null references public.businesses(id),
  branch_id uuid references public.branches(id),
  subledger_type text check (subledger_type in ('order', 'group_order', 'supplier', 'shift', 'staff', 'investor', 'expense')),
  subledger_id uuid,
  tax_code text check (tax_code in ('sale', 'advance', 'refund', 'advance_refund', 'purchase', 'expense', 'adjustment', 'opening')),
  vat_base_halalas bigint,
  memo text not null default '' check (length(memo) <= 300),
  check ((debit_halalas = 0) <> (credit_halalas = 0)),
  unique (entry_id, line_no),
  foreign key (entry_id, legal_entity_id) references public.journal_entries(id, legal_entity_id),
  foreign key (account_id, legal_entity_id) references public.ledger_accounts(id, legal_entity_id)
);
create index journal_lines_account on public.journal_lines (account_id, business_id);
create index journal_lines_subledger on public.journal_lines (subledger_type, subledger_id);

-- Posted entries never change. Corrections are reversing or adjusting entries.
create or replace function public.ledger_immutable()
returns trigger language plpgsql as $$
begin
  raise exception 'Posted journal entries cannot be changed or deleted; post a reversal instead';
end $$;
create trigger journal_entries_immutable before update or delete on public.journal_entries
  for each row execute function public.ledger_immutable();
create trigger journal_lines_immutable before update or delete on public.journal_lines
  for each row execute function public.ledger_immutable();
create trigger journal_entries_no_truncate before truncate on public.journal_entries
  for each statement execute function public.ledger_immutable();
create trigger journal_lines_no_truncate before truncate on public.journal_lines
  for each statement execute function public.ledger_immutable();

-- Debits equal credits for every entry (checked at commit, in addition to the posting function).
create or replace function public.ledger_check_balance()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_debit bigint;
  v_credit bigint;
  v_count integer;
begin
  select coalesce(sum(debit_halalas), 0), coalesce(sum(credit_halalas), 0), count(*)
    into v_debit, v_credit, v_count
  from public.journal_lines where entry_id = new.entry_id;
  if v_debit <> v_credit or v_count < 2 then
    raise exception 'Journal entry is not balanced (debits %, credits %, lines %)', v_debit, v_credit, v_count;
  end if;
  return null;
end $$;
create constraint trigger journal_lines_balanced after insert on public.journal_lines
  deferrable initially deferred for each row execute function public.ledger_check_balance();

-- ============================================================================ posting queue (outbox)
create table public.posting_events (
  id bigint generated always as identity primary key,
  business_id uuid not null references public.businesses(id),
  source_type text not null check (source_type in ('order', 'payment', 'refund', 'group_order', 'shift',
    'cash_movement', 'expense', 'purchase', 'supplier_payment', 'settlement', 'bank_deposit', 'distribution')),
  source_id uuid not null,
  source_event text not null,
  event_date date not null,
  status text not null default 'pending' check (status in ('pending', 'posted', 'failed', 'blocked', 'skipped')),
  attempts integer not null default 0,
  last_error text,
  journal_entry_id uuid references public.journal_entries(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_type, source_id, source_event)
);
create index posting_events_open on public.posting_events (business_id, status) where status in ('pending', 'failed', 'blocked');

-- ============================================================================ journal drafts (manual, opening, adjustments)
create table public.journal_drafts (
  id uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  business_id uuid not null references public.businesses(id),
  branch_id uuid references public.branches(id),
  kind text not null check (kind in ('manual', 'opening', 'reversal', 'adjustment', 'cogs', 'distribution')),
  entry_date date not null,
  description text not null check (length(trim(description)) between 3 and 500),
  lines jsonb not null check (jsonb_typeof(lines) = 'array'),
  status text not null default 'submitted' check (status in ('submitted', 'approved', 'rejected', 'posted')),
  reverses_entry_id uuid references public.journal_entries(id),
  evidence_reference text not null default '' check (length(evidence_reference) <= 300),
  meta jsonb not null default '{}',
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  prepared_by uuid not null references auth.users(id),
  prepared_at timestamptz not null default now(),
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  decision_note text,
  journal_entry_id uuid references public.journal_entries(id),
  check (decided_by is null or decided_by <> prepared_by)
);

-- ============================================================================ helpers
create or replace function public.riyadh_today()
returns date language sql stable set search_path = public as $$
  select public.business_date_key()::date $$;

-- A permission for a whole legal entity: group-wide, or held in every active business of the entity.
create or replace function public.ledger_entity_can(p_entity uuid, p_permission text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_group_permission(p_permission)
    or (exists (select 1 from public.businesses b where b.legal_entity_id = p_entity and b.active)
        and not exists (select 1 from public.businesses b where b.legal_entity_id = p_entity and b.active
                        and not public.has_permission(b.id, p_permission)));
$$;

-- Readable by anyone holding finance.reports in at least one business of the entity.
create or replace function public.ledger_entity_visible(p_entity uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_group_permission('finance.reports')
    or exists (select 1 from public.businesses b where b.legal_entity_id = p_entity
               and (public.has_permission(b.id, 'finance.reports') or public.has_permission(b.id, 'finance.journal.post')));
$$;

create or replace function public.ledger_period_for(p_entity uuid, p_date date)
returns public.accounting_periods language plpgsql security definer set search_path = public as $$
declare
  v_start date := date_trunc('month', p_date)::date;
  v_period public.accounting_periods;
begin
  insert into public.accounting_periods (legal_entity_id, period_start, period_end)
  values (p_entity, v_start, (v_start + interval '1 month' - interval '1 day')::date)
  on conflict (legal_entity_id, period_start) do nothing;
  select * into v_period from public.accounting_periods where legal_entity_id = p_entity and period_start = v_start;
  return v_period;
end $$;

create or replace function public.ledger_account_for(p_entity uuid, p_business uuid, p_key text)
returns uuid language sql stable security definer set search_path = public as $$
  select m.account_id from public.account_mappings m
  join public.ledger_accounts a on a.id = m.account_id and a.active
  where m.legal_entity_id = p_entity and m.mapping_key = p_key
    and (m.business_id = p_business or m.business_id is null)
  order by m.business_id nulls last limit 1;
$$;

create or replace function public.ledger_next_number(p_entity uuid, p_year integer)
returns text language plpgsql security definer set search_path = public as $$
declare
  v_n integer;
begin
  insert into public.journal_counters (legal_entity_id, year, last_number) values (p_entity, p_year, 1)
  on conflict (legal_entity_id, year) do update set last_number = journal_counters.last_number + 1
  returning last_number into v_n;
  return 'JE-' || p_year || '-' || lpad(v_n::text, 6, '0');
end $$;

-- ============================================================================ the posting service
-- Lines: [{ key | account_id, debit, credit, business_id?, branch_id?, subledger_type?, subledger_id?,
--           tax_code?, vat_base?, memo? }]. Lines with zero on both sides are dropped.
-- Errors with SQLSTATE KY001 mean "blocked by missing configuration", KY002 "nothing to post here".
create or replace function public.ledger_post(
  p_business uuid, p_branch uuid, p_date date, p_kind text,
  p_source_type text, p_source_id uuid, p_source_event text, p_idempotency_key text,
  p_description text, p_lines jsonb,
  p_prepared_by uuid default null, p_approved_by uuid default null,
  p_draft uuid default null, p_reverses uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_existing uuid;
  v_entity uuid;
  v_le public.legal_entities;
  v_period public.accounting_periods;
  v_date date := p_date;
  v_source_date date;
  v_entry uuid;
  v_line jsonb;
  v_n integer := 0;
  v_account uuid;
  v_line_business uuid;
  v_debit bigint;
  v_credit bigint;
  v_total_debit bigint := 0;
  v_total_credit bigint := 0;
  v_resolved jsonb := '[]';
begin
  select id into v_existing from public.journal_entries where idempotency_key = p_idempotency_key;
  if v_existing is not null then return v_existing; end if;

  select legal_entity_id into v_entity from public.businesses where id = p_business;
  if v_entity is null then
    raise exception 'Legal entity not configured for this business' using errcode = 'KY001';
  end if;
  select * into v_le from public.legal_entities where id = v_entity;
  if v_le.ledger_start_date is null then
    raise exception 'Accounting cutoff date not configured for this legal entity' using errcode = 'KY001';
  end if;
  if v_date < v_le.ledger_start_date then
    if p_kind = 'automatic' then
      raise exception 'Before the accounting cutoff date (covered by opening balances)' using errcode = 'KY002';
    end if;
    raise exception 'The date is before the accounting cutoff date';
  end if;

  v_period := public.ledger_period_for(v_entity, v_date);
  if v_period.status = 'closed' then
    if p_kind <> 'automatic' then raise exception 'That accounting period is closed'; end if;
    -- A late automatic item goes into the current open period with its original date kept.
    v_source_date := v_date;
    v_date := greatest(public.riyadh_today(), v_le.ledger_start_date);
    v_period := public.ledger_period_for(v_entity, v_date);
    if v_period.status = 'closed' then
      raise exception 'No open accounting period for a late item' using errcode = 'KY001';
    end if;
  end if;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_debit := coalesce((v_line->>'debit')::bigint, 0);
    v_credit := coalesce((v_line->>'credit')::bigint, 0);
    if v_debit < 0 or v_credit < 0 then raise exception 'Journal amounts cannot be negative'; end if;
    continue when v_debit = 0 and v_credit = 0;
    if v_debit > 0 and v_credit > 0 then raise exception 'A journal line is either a debit or a credit'; end if;
    v_line_business := coalesce((v_line->>'business_id')::uuid, p_business);
    if not exists (select 1 from public.businesses where id = v_line_business and legal_entity_id = v_entity) then
      raise exception 'A journal line belongs to a business of another legal entity';
    end if;
    if v_line ? 'account_id' then
      select id into v_account from public.ledger_accounts
      where id = (v_line->>'account_id')::uuid and legal_entity_id = v_entity and active;
      if v_account is null then raise exception 'Unknown or inactive account for this legal entity'; end if;
    else
      v_account := public.ledger_account_for(v_entity, v_line_business, v_line->>'key');
      if v_account is null then
        raise exception 'Account mapping missing: %', v_line->>'key' using errcode = 'KY001';
      end if;
    end if;
    v_n := v_n + 1;
    v_total_debit := v_total_debit + v_debit;
    v_total_credit := v_total_credit + v_credit;
    v_resolved := v_resolved || jsonb_build_object('n', v_n, 'account_id', v_account, 'debit', v_debit,
      'credit', v_credit, 'business_id', v_line_business,
      'branch_id', coalesce(v_line->>'branch_id', p_branch::text),
      'subledger_type', v_line->>'subledger_type', 'subledger_id', v_line->>'subledger_id',
      'tax_code', v_line->>'tax_code', 'vat_base', v_line->>'vat_base', 'memo', coalesce(v_line->>'memo', ''));
  end loop;

  if v_n = 0 then raise exception 'Nothing to post' using errcode = 'KY002'; end if;
  if v_n < 2 or v_total_debit <> v_total_credit then
    raise exception 'Journal entry is not balanced (debits %, credits %)', v_total_debit, v_total_credit;
  end if;

  insert into public.journal_entries (legal_entity_id, business_id, branch_id, entry_number, entry_date, source_date,
    period_id, kind, source_type, source_id, source_event, idempotency_key, description, reverses_entry_id,
    draft_id, prepared_by, approved_by, total_halalas)
  values (v_entity, p_business, p_branch, public.ledger_next_number(v_entity, extract(year from v_date)::int),
    v_date, v_source_date, v_period.id, p_kind, p_source_type, p_source_id, p_source_event, p_idempotency_key,
    left(coalesce(p_description, ''), 500), p_reverses, p_draft, p_prepared_by, p_approved_by, v_total_debit)
  returning id into v_entry;

  insert into public.journal_lines (entry_id, legal_entity_id, line_no, account_id, debit_halalas, credit_halalas,
    business_id, branch_id, subledger_type, subledger_id, tax_code, vat_base_halalas, memo)
  select v_entry, v_entity, (l->>'n')::int, (l->>'account_id')::uuid, (l->>'debit')::bigint, (l->>'credit')::bigint,
    (l->>'business_id')::uuid, (l->>'branch_id')::uuid, l->>'subledger_type', (l->>'subledger_id')::uuid,
    l->>'tax_code', (l->>'vat_base')::bigint, left(l->>'memo', 300)
  from jsonb_array_elements(v_resolved) l;
  return v_entry;
end $$;

-- ============================================================================ queue processing
-- ledger_build_event (rules) is defined in the next migration; this stub keeps this file self-contained.
create or replace function public.ledger_build_event(p_event public.posting_events)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  raise exception 'No posting rule for %.%', p_event.source_type, p_event.source_event using errcode = 'KY001';
end $$;

create or replace function public.ledger_process_event(p_event_id bigint)
returns text language plpgsql security definer set search_path = public as $$
declare
  v_event public.posting_events;
  v_built jsonb;
  v_entry uuid;
  v_status text;
  v_error text;
begin
  select * into v_event from public.posting_events where id = p_event_id for update;
  if v_event.id is null or v_event.status = 'posted' then return coalesce(v_event.status, 'missing'); end if;
  begin
    v_built := public.ledger_build_event(v_event);
    if v_built is null then raise exception 'Nothing to post' using errcode = 'KY002'; end if;
    v_entry := public.ledger_post(
      v_event.business_id, nullif(v_built->>'branch_id', '')::uuid, (v_built->>'date')::date, 'automatic',
      v_event.source_type, v_event.source_id, v_event.source_event,
      v_event.source_type || ':' || v_event.source_id || ':' || v_event.source_event,
      v_built->>'description', v_built->'lines', auth.uid(), null, null, null);
    v_status := 'posted';
    v_error := null;
  exception
    when sqlstate 'KY001' then v_status := 'blocked'; v_error := sqlerrm;
    when sqlstate 'KY002' then v_status := 'skipped'; v_error := sqlerrm;
    when others then v_status := 'failed'; v_error := sqlerrm;
  end;
  update public.posting_events set status = v_status, last_error = v_error, journal_entry_id = v_entry,
    attempts = attempts + 1, updated_at = now()
  where id = v_event.id;
  return v_status;
end $$;

create or replace function public.ledger_on_event_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.ledger_process_event(new.id);
  return null;
exception when others then
  -- Never let accounting stop the business transaction; the event stays in the queue.
  return null;
end $$;
create constraint trigger posting_events_process after insert on public.posting_events
  deferrable initially deferred for each row execute function public.ledger_on_event_insert();

-- Called by source triggers, in the same transaction as the business event.
create or replace function public.ledger_enqueue(p_business uuid, p_source_type text, p_source_id uuid,
  p_event text, p_date date)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_business is null or p_source_id is null then return; end if;
  insert into public.posting_events (business_id, source_type, source_id, source_event, event_date)
  values (p_business, p_source_type, p_source_id, p_event, coalesce(p_date, public.riyadh_today()))
  on conflict (source_type, source_id, source_event) do nothing;
end $$;

-- Retry failed or blocked events (after fixing the cause). Needs finance.journal.post in each business.
create or replace function public.ledger_retry_events(p_business uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id bigint;
  v_status text;
  v_result jsonb := '{}';
begin
  if p_business is not null and not public.has_permission(p_business, 'finance.journal.post') then
    raise exception 'Journal posting permission required';
  end if;
  for v_id in
    select e.id from public.posting_events e
    where e.status in ('pending', 'failed', 'blocked')
      and (p_business is null or e.business_id = p_business)
      and public.has_permission(e.business_id, 'finance.journal.post')
    order by e.id
  loop
    v_status := public.ledger_process_event(v_id);
    v_result := jsonb_set(v_result, array[v_status], to_jsonb(coalesce((v_result->>v_status)::int, 0) + 1));
  end loop;
  perform public.write_group_audit('LEDGER_EVENTS_RETRIED', 'Posting queue retried', p_business, v_result);
  return v_result;
end $$;

-- ============================================================================ legal entity accounting settings
create or replace function public.ledger_save_entity_settings(p_entity uuid, p_vat_status text,
  p_vat_return_period text, p_ledger_start_date date)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_le public.legal_entities;
begin
  if not (public.ledger_entity_can(p_entity, 'finance.period.close') or public.has_group_permission('group.businesses')) then
    raise exception 'Period closing permission required for this legal entity';
  end if;
  select * into v_le from public.legal_entities where id = p_entity for update;
  if v_le.id is null then raise exception 'Unknown legal entity'; end if;
  if p_vat_status not in ('unknown', 'not_registered', 'registered', 'group_registered') then
    raise exception 'Invalid VAT status';
  end if;
  if p_ledger_start_date is distinct from v_le.ledger_start_date then
    if exists (select 1 from public.journal_entries where legal_entity_id = p_entity) then
      raise exception 'The accounting cutoff date cannot change after entries have been posted';
    end if;
    if p_ledger_start_date is not null and extract(day from p_ledger_start_date) <> 1 then
      raise exception 'The accounting cutoff date must be the first day of a month';
    end if;
  end if;
  update public.legal_entities set vat_status = p_vat_status,
    vat_registered = p_vat_status in ('registered', 'group_registered'),
    vat_return_period = nullif(p_vat_return_period, ''), ledger_start_date = p_ledger_start_date,
    updated_at = public.now_ms()
  where id = p_entity;
  perform public.write_group_audit('LEDGER_ENTITY_SETTINGS', 'Accounting settings changed for ' || v_le.name, null,
    jsonb_build_object('legal_entity_id', p_entity, 'vat_status', p_vat_status, 'vat_return_period', p_vat_return_period,
      'ledger_start_date', p_ledger_start_date, 'previous_start', v_le.ledger_start_date));
end $$;

-- Re-point a mapping key to another account (accountant review of the chart).
create or replace function public.ledger_set_mapping(p_entity uuid, p_business uuid, p_key text, p_account uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.ledger_entity_can(p_entity, 'finance.adjustment.approve') then
    raise exception 'Adjustment approval permission required for this legal entity';
  end if;
  if not exists (select 1 from public.ledger_accounts where id = p_account and legal_entity_id = p_entity and active) then
    raise exception 'Unknown or inactive account for this legal entity';
  end if;
  if p_business is not null and not exists (select 1 from public.businesses where id = p_business and legal_entity_id = p_entity) then
    raise exception 'That business does not belong to this legal entity';
  end if;
  insert into public.account_mappings (legal_entity_id, business_id, mapping_key, account_id)
  values (p_entity, p_business, p_key, p_account)
  on conflict (legal_entity_id, coalesce(business_id, '00000000-0000-0000-0000-000000000000'::uuid), mapping_key)
  do update set account_id = excluded.account_id;
  perform public.write_group_audit('LEDGER_MAPPING_CHANGED', 'Account mapping ' || p_key || ' changed', p_business,
    jsonb_build_object('legal_entity_id', p_entity, 'key', p_key, 'account_id', p_account));
end $$;

-- Add or rename an account (never delete; deactivate instead when it has no balance).
create or replace function public.ledger_save_account(p_entity uuid, p_code text, p_name text, p_name_ar text,
  p_name_ms text, p_class text, p_subclass text, p_cash_flow text, p_reconcile boolean, p_active boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_normal text;
begin
  if not public.ledger_entity_can(p_entity, 'finance.adjustment.approve') then
    raise exception 'Adjustment approval permission required for this legal entity';
  end if;
  v_normal := case when p_class in ('asset', 'expense') then 'debit' else 'credit' end;
  if p_subclass = 'contra_revenue' then v_normal := 'debit'; end if;
  insert into public.ledger_accounts (legal_entity_id, code, name, name_ar, name_ms, class, subclass, normal_balance,
    cash_flow_section, reconcile, active)
  values (p_entity, p_code, trim(p_name), nullif(trim(p_name_ar), ''), nullif(trim(p_name_ms), ''), p_class, p_subclass,
    v_normal, nullif(p_cash_flow, ''), coalesce(p_reconcile, false), coalesce(p_active, true))
  on conflict (legal_entity_id, code) do update set name = excluded.name, name_ar = excluded.name_ar,
    name_ms = excluded.name_ms, cash_flow_section = excluded.cash_flow_section, reconcile = excluded.reconcile,
    active = excluded.active
  returning id into v_id;
  if not coalesce(p_active, true) and exists (
      select 1 from public.journal_lines where account_id = v_id
      group by account_id having sum(debit_halalas) <> sum(credit_halalas)) then
    raise exception 'An account with a balance cannot be deactivated';
  end if;
  perform public.write_group_audit('LEDGER_ACCOUNT_SAVED', 'Account ' || p_code || ' saved', null,
    jsonb_build_object('legal_entity_id', p_entity, 'code', p_code));
  return v_id;
end $$;

-- ============================================================================ manual journals, opening balances, reversals
-- Preparing needs finance.journal.post; approving needs finance.adjustment.approve (MFA when required)
-- and must be a different person. Opening balances and reversals follow the same rule.
create or replace function public.ledger_prepare_journal(p_business uuid, p_kind text, p_entry_date date,
  p_description text, p_lines jsonb, p_idempotency_key text, p_evidence text default '', p_branch uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_entity uuid;
  v_le public.legal_entities;
  v_line jsonb;
  v_debit bigint := 0;
  v_credit bigint := 0;
begin
  if not public.has_permission(p_business, 'finance.journal.post') then
    raise exception 'Journal posting permission required';
  end if;
  if p_kind not in ('manual', 'opening', 'adjustment') then raise exception 'Invalid journal kind'; end if;
  select id into v_id from public.journal_drafts where idempotency_key = p_idempotency_key;
  if v_id is not null then return v_id; end if;
  select legal_entity_id into v_entity from public.businesses where id = p_business;
  if v_entity is null then raise exception 'Legal entity not configured for this business'; end if;
  select * into v_le from public.legal_entities where id = v_entity;
  if v_le.ledger_start_date is null then raise exception 'Accounting cutoff date not configured for this legal entity'; end if;
  if p_kind = 'opening' then
    if p_entry_date <> v_le.ledger_start_date then
      raise exception 'Opening balances are dated on the accounting cutoff date';
    end if;
    if exists (select 1 from public.journal_drafts where legal_entity_id = v_entity and business_id = p_business
               and kind = 'opening' and status in ('submitted', 'approved', 'posted')) then
      raise exception 'Opening balances for this business already exist; correct them with an adjustment';
    end if;
  elsif p_entry_date < v_le.ledger_start_date then
    raise exception 'The date is before the accounting cutoff date';
  end if;
  if (public.ledger_period_for(v_entity, p_entry_date)).status = 'closed' then
    raise exception 'That accounting period is closed';
  end if;
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) < 2 then
    raise exception 'A journal needs at least two lines';
  end if;
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    if not (v_line ? 'account_id') then raise exception 'Every line needs an account'; end if;
    if not exists (select 1 from public.ledger_accounts where id = (v_line->>'account_id')::uuid
                   and legal_entity_id = v_entity and active) then
      raise exception 'Unknown or inactive account for this legal entity';
    end if;
    if v_line ? 'business_id' and not public.has_permission((v_line->>'business_id')::uuid, 'finance.journal.post') then
      raise exception 'Journal posting permission required for every business on the journal';
    end if;
    if coalesce((v_line->>'debit')::bigint, 0) < 0 or coalesce((v_line->>'credit')::bigint, 0) < 0 then
      raise exception 'Journal amounts cannot be negative';
    end if;
    v_debit := v_debit + coalesce((v_line->>'debit')::bigint, 0);
    v_credit := v_credit + coalesce((v_line->>'credit')::bigint, 0);
  end loop;
  if v_debit <> v_credit or v_debit = 0 then
    raise exception 'Journal entry is not balanced (debits %, credits %)', v_debit, v_credit;
  end if;
  insert into public.journal_drafts (legal_entity_id, business_id, branch_id, kind, entry_date, description, lines,
    evidence_reference, idempotency_key, prepared_by)
  values (v_entity, p_business, p_branch, p_kind, p_entry_date, trim(p_description), p_lines, coalesce(p_evidence, ''),
    p_idempotency_key, auth.uid())
  returning id into v_id;
  perform public.write_group_audit('JOURNAL_PREPARED', 'Journal prepared: ' || trim(p_description), p_business,
    jsonb_build_object('draft_id', v_id, 'kind', p_kind, 'total', v_debit));
  return v_id;
end $$;

-- A reversal is prepared as a draft (swapped lines) and needs the same independent approval.
create or replace function public.ledger_prepare_reversal(p_entry uuid, p_reason text, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_entry public.journal_entries;
  v_id uuid;
  v_date date;
begin
  select * into v_entry from public.journal_entries where id = p_entry;
  if v_entry.id is null then raise exception 'Unknown journal entry'; end if;
  if not public.has_permission(v_entry.business_id, 'finance.journal.post') then
    raise exception 'Journal posting permission required';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then raise exception 'A reason is required'; end if;
  if exists (select 1 from public.journal_entries where reverses_entry_id = p_entry)
     or exists (select 1 from public.journal_drafts where reverses_entry_id = p_entry and status in ('submitted', 'approved')) then
    raise exception 'This entry is already reversed or has a reversal waiting for approval';
  end if;
  if v_entry.kind = 'reversal' then raise exception 'A reversal cannot be reversed; post a new entry instead'; end if;
  select id into v_id from public.journal_drafts where idempotency_key = p_idempotency_key;
  if v_id is not null then return v_id; end if;
  v_date := greatest(v_entry.entry_date, public.riyadh_today());
  insert into public.journal_drafts (legal_entity_id, business_id, branch_id, kind, entry_date, description, lines,
    reverses_entry_id, idempotency_key, prepared_by)
  select v_entry.legal_entity_id, v_entry.business_id, v_entry.branch_id, 'reversal', v_date,
    'Reversal of ' || v_entry.entry_number || ': ' || trim(p_reason),
    jsonb_agg(jsonb_build_object('account_id', l.account_id, 'debit', l.credit_halalas, 'credit', l.debit_halalas,
      'business_id', l.business_id, 'branch_id', l.branch_id, 'subledger_type', l.subledger_type,
      'subledger_id', l.subledger_id, 'tax_code', l.tax_code,
      'vat_base', case when l.vat_base_halalas is null then null else -l.vat_base_halalas end,
      'memo', 'Reversal of ' || v_entry.entry_number) order by l.line_no),
    p_entry, p_idempotency_key, auth.uid()
  from public.journal_lines l where l.entry_id = p_entry
  returning id into v_id;
  perform public.write_group_audit('JOURNAL_REVERSAL_PREPARED', 'Reversal prepared for ' || v_entry.entry_number,
    v_entry.business_id, jsonb_build_object('entry_id', p_entry, 'draft_id', v_id, 'reason', trim(p_reason)));
  return v_id;
end $$;

create or replace function public.ledger_approve_journal(p_draft uuid, p_note text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_draft public.journal_drafts;
  v_entry uuid;
  v_kind text;
begin
  select * into v_draft from public.journal_drafts where id = p_draft for update;
  if v_draft.id is null then raise exception 'Unknown journal'; end if;
  if v_draft.status = 'posted' then return v_draft.journal_entry_id; end if;
  if v_draft.status <> 'submitted' then raise exception 'Only submitted journals can be approved'; end if;
  if not public.has_permission(v_draft.business_id, 'finance.adjustment.approve') then
    raise exception 'Adjustment approval permission required';
  end if;
  if v_draft.prepared_by = auth.uid() then
    raise exception 'A journal must be approved by someone other than the person who prepared it';
  end if;
  v_kind := case v_draft.kind when 'opening' then 'opening' when 'reversal' then 'reversal'
    when 'cogs' then 'cogs' when 'distribution' then 'distribution' when 'adjustment' then 'adjustment' else 'manual' end;
  v_entry := public.ledger_post(v_draft.business_id, v_draft.branch_id, v_draft.entry_date, v_kind,
    'journal_draft', v_draft.id, v_draft.kind, 'draft:' || v_draft.id, v_draft.description, v_draft.lines,
    v_draft.prepared_by, auth.uid(), v_draft.id, v_draft.reverses_entry_id);
  update public.journal_drafts set status = 'posted', decided_by = auth.uid(), decided_at = now(),
    decision_note = nullif(trim(coalesce(p_note, '')), ''), journal_entry_id = v_entry
  where id = v_draft.id;
  if v_draft.kind = 'cogs' then
    perform public.ledger_save_valuation(v_draft);   -- month-end valuation becomes next month's opening
  end if;
  perform public.write_group_audit('JOURNAL_APPROVED', 'Journal approved and posted: ' || v_draft.description,
    v_draft.business_id, jsonb_build_object('draft_id', v_draft.id, 'entry_id', v_entry, 'kind', v_draft.kind));
  return v_entry;
end $$;

create or replace function public.ledger_reject_journal(p_draft uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_draft public.journal_drafts;
begin
  select * into v_draft from public.journal_drafts where id = p_draft for update;
  if v_draft.id is null then raise exception 'Unknown journal'; end if;
  if v_draft.status <> 'submitted' then raise exception 'Only submitted journals can be rejected'; end if;
  if not (public.has_permission(v_draft.business_id, 'finance.adjustment.approve') or v_draft.prepared_by = auth.uid()) then
    raise exception 'Adjustment approval permission required';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'A reason is required'; end if;
  update public.journal_drafts set status = 'rejected',
    decided_by = case when prepared_by = auth.uid() then null else auth.uid() end,
    decided_at = now(), decision_note = trim(p_reason)
  where id = v_draft.id;
  perform public.write_group_audit('JOURNAL_REJECTED', 'Journal rejected: ' || v_draft.description,
    v_draft.business_id, jsonb_build_object('draft_id', v_draft.id, 'reason', trim(p_reason)));
end $$;

-- ============================================================================ RLS
alter table public.ledger_accounts enable row level security;
alter table public.account_mappings enable row level security;
alter table public.accounting_periods enable row level security;
alter table public.period_reopen_requests enable row level security;
alter table public.journal_counters enable row level security;
alter table public.journal_entries enable row level security;
alter table public.journal_lines enable row level security;
alter table public.posting_events enable row level security;
alter table public.journal_drafts enable row level security;

revoke all on public.ledger_accounts, public.account_mappings, public.accounting_periods, public.period_reopen_requests,
  public.journal_counters, public.journal_entries, public.journal_lines, public.posting_events, public.journal_drafts
  from public, anon, authenticated;

create policy ledger_accounts_read on public.ledger_accounts for select to authenticated
  using (public.ledger_entity_visible(legal_entity_id));
create policy account_mappings_read on public.account_mappings for select to authenticated
  using (public.ledger_entity_visible(legal_entity_id));
create policy accounting_periods_read on public.accounting_periods for select to authenticated
  using (public.ledger_entity_visible(legal_entity_id));
create policy period_reopen_read on public.period_reopen_requests for select to authenticated
  using (exists (select 1 from public.accounting_periods p where p.id = period_id and public.ledger_entity_visible(p.legal_entity_id)));
create policy journal_entries_read on public.journal_entries for select to authenticated
  using (public.has_permission(business_id, 'finance.reports'));
create policy journal_lines_read on public.journal_lines for select to authenticated
  using (public.has_permission(business_id, 'finance.reports'));
create policy posting_events_read on public.posting_events for select to authenticated
  using (public.has_permission(business_id, 'finance.reports') or public.has_permission(business_id, 'finance.journal.post'));
create policy journal_drafts_read on public.journal_drafts for select to authenticated
  using (public.has_permission(business_id, 'finance.reports') or public.has_permission(business_id, 'finance.journal.post')
         or public.has_permission(business_id, 'finance.adjustment.approve'));

grant select on public.ledger_accounts, public.account_mappings, public.accounting_periods, public.period_reopen_requests,
  public.journal_entries, public.journal_lines, public.posting_events, public.journal_drafts to authenticated;

-- ============================================================================ function grants (deny by default)
revoke all on function public.ledger_seed_entity(uuid), public.ledger_on_entity_insert(), public.ledger_immutable(),
  public.ledger_check_balance(), public.riyadh_today(), public.ledger_entity_can(uuid, text),
  public.ledger_entity_visible(uuid), public.ledger_period_for(uuid, date), public.ledger_account_for(uuid, uuid, text),
  public.ledger_next_number(uuid, integer),
  public.ledger_post(uuid, uuid, date, text, text, uuid, text, text, text, jsonb, uuid, uuid, uuid, uuid),
  public.ledger_build_event(public.posting_events), public.ledger_process_event(bigint), public.ledger_on_event_insert(),
  public.ledger_enqueue(uuid, text, uuid, text, date), public.ledger_retry_events(uuid),
  public.ledger_save_entity_settings(uuid, text, text, date), public.ledger_set_mapping(uuid, uuid, text, uuid),
  public.ledger_save_account(uuid, text, text, text, text, text, text, text, boolean, boolean),
  public.ledger_prepare_journal(uuid, text, date, text, jsonb, text, text, uuid),
  public.ledger_prepare_reversal(uuid, text, text), public.ledger_approve_journal(uuid, text),
  public.ledger_reject_journal(uuid, text)
  from public, anon, authenticated;

grant execute on function public.ledger_retry_events(uuid), public.ledger_save_entity_settings(uuid, text, text, date),
  public.ledger_set_mapping(uuid, uuid, text, uuid),
  public.ledger_save_account(uuid, text, text, text, text, text, text, text, boolean, boolean),
  public.ledger_prepare_journal(uuid, text, date, text, jsonb, text, text, uuid),
  public.ledger_prepare_reversal(uuid, text, text), public.ledger_approve_journal(uuid, text),
  public.ledger_reject_journal(uuid, text), public.ledger_entity_can(uuid, text), public.ledger_entity_visible(uuid)
  to authenticated;
