import { getSupabase, throwIfError } from "@/lib/supabase";

/**
 * Phase 3B general ledger. Every read and write goes through a database function that checks the
 * caller's finance permissions itself; the screens only decide what to show.
 */

export type FigureState = "preliminary" | "reconciled";

export interface LedgerBranch {
  id: string;
  code: string;
  name: string;
}

export interface LedgerBusiness {
  id: string;
  code: string;
  name: string;
  name_ar?: string | null;
  name_ms?: string | null;
  business_type: string;
  can: string[];
  branches: LedgerBranch[];
}

export interface LedgerEntity {
  id: string;
  name: string;
  legal_name_en: string | null;
  vat_number: string | null;
  vat_status: string;
  vat_return_period: string;
  ledger_start_date: string | null;
  can: string[];
  businesses: LedgerBusiness[];
}

export interface MyEntities {
  entities: LedgerEntity[];
  unlinked: Array<{ id: string; code: string; name: string; name_ar?: string | null; name_ms?: string | null }>;
}

export interface NamedAccount {
  code: string;
  name: string;
  name_ar?: string | null;
  name_ms?: string | null;
}

export interface AccountRow extends NamedAccount {
  account_id: string;
  class: string;
  subclass: string;
}

export interface TrialBalanceRow extends AccountRow {
  normal_balance: string;
  opening: number;
  debit: number;
  credit: number;
  closing: number;
}

export interface ReportBase {
  status: FigureState;
  partial: boolean;
}

export interface TrialBalance extends ReportBase {
  from: string;
  to: string;
  rows: TrialBalanceRow[];
  total_debit: number;
  total_credit: number;
}

export interface PnlSummary {
  revenue: number;
  returns: number;
  net_revenue: number;
  cost_of_sales: number;
  gross_profit: number;
  operating_expenses: number;
  other_income: number;
  net_result: number;
}

export interface ProfitAndLoss extends ReportBase {
  from: string;
  to: string;
  rows: Array<AccountRow & { amount: number }>;
  summary: PnlSummary;
}

export interface BalanceSheet extends ReportBase {
  as_of: string;
  rows: Array<AccountRow & { amount: number }>;
  total_assets: number;
  total_liabilities: number;
  total_equity: number;
  current_result: number;
  balanced: boolean;
}

export interface CashFlow extends ReportBase {
  from: string;
  to: string;
  rows: Array<NamedAccount & { section: string; inflow: number; outflow: number }>;
  opening_cash: number;
  closing_cash: number;
  net_change: number;
  internal_transfers: number;
}

export type SubledgerKind = "receivables" | "payables" | "advances" | "security_deposits";

export interface Subledger {
  kind: SubledgerKind;
  as_of: string;
  status: FigureState;
  rows: Array<{
    subledger_type: string;
    subledger_id: string;
    label: string;
    balance: number;
    first_date: string;
    d0_30: number | null;
    d31_60: number | null;
    d61_90: number | null;
    d90_plus: number | null;
  }>;
}

export interface VatWorking {
  from: string;
  to: string;
  status: FigureState;
  note: string;
  legal_entity: string;
  vat_number: string | null;
  vat_status: string;
  vat_return_period: string;
  output_vat: number;
  input_vat: number;
  rows: Array<{ side: "input" | "output"; tax_code: string; base: number; vat: number; lines: number }>;
}

export interface AccountLines {
  account: NamedAccount & { id: string; class: string; normal_balance: string };
  opening: number;
  lines: Array<{
    entry_id: string;
    entry_number: string;
    entry_date: string;
    source_date: string | null;
    kind: string;
    description: string;
    memo: string;
    debit: number;
    credit: number;
    source_type: string | null;
    source_label: string | null;
    subledger_label: string | null;
  }>;
}

export interface EntryDetail {
  id: string;
  entry_number: string;
  entry_date: string;
  source_date: string | null;
  kind: string;
  description: string;
  source_type: string | null;
  source_event: string | null;
  source_label: string | null;
  idempotency_key: string;
  total_halalas: number;
  posted_at: string;
  prepared_by_name: string | null;
  approved_by_name: string | null;
  reverses_entry_id: string | null;
  reversed_by: string | null;
  lines: Array<
    NamedAccount & {
      line_no: number;
      debit: number;
      credit: number;
      memo: string;
      tax_code: string | null;
      vat_base: number | null;
      subledger_type: string | null;
      subledger_label: string | null;
    }
  >;
}

export interface Dashboard {
  legal_entity: { id: string; name: string; vat_status: string; vat_number: string | null; ledger_start_date: string | null };
  month: PnlSummary;
  month_status: FigureState;
  cash: Array<NamedAccount & { balance: number }>;
  queue: Partial<Record<"posted" | "failed" | "blocked" | "skipped" | "pending", number>>;
  pending_journals: number;
  pending_expenses: number;
}

export interface ClearingReport {
  from: string;
  to: string;
  days: Array<{
    business_date: string;
    method: string;
    system_taken: number;
    system_refunded: number;
    reported_gross: number;
    reported_refunds: number;
    fees: number;
    net: number;
    difference: number;
    status: "matched" | "difference" | "missing_report";
    terminals: string | null;
  }>;
  clearing_balances: Array<NamedAccount & { balance: number }>;
}

export interface DailyCash {
  date: string;
  shifts: Array<{
    shift_id: string;
    cashier: string;
    terminal: string;
    status: string;
    opening: number;
    expected: number;
    counted: number | null;
    difference: number | null;
  }>;
  deposits: Array<{ id: string; amount_halalas: number; reference: string }>;
  open_shifts: number;
  unreviewed_shifts: number;
  safe_balance: number;
}

export interface PeriodChecklist {
  ready: boolean;
  period: AccountingPeriod;
  checks: Array<{ code: string; ok: boolean; count: number }>;
}

export interface AccountingPeriod {
  id: string;
  legal_entity_id: string;
  period_start: string;
  period_end: string;
  status: "open" | "closed";
  closed_at: string | null;
}

export interface InventoryValuation {
  business_id: string;
  period_start: string;
  period_end: string;
  ledger_inventory: number;
  closing_value: number;
  cogs: number;
  uncosted_items: number;
  items: Array<{
    inventory_id: string;
    name: string;
    unit: string;
    opening_qty: number | null;
    opening_value: number | null;
    purchased_qty: number;
    purchased_value: number;
    closing_qty: number;
    unit_cost: number | null;
    closing_value: number | null;
    costed: boolean;
    warning: string | null;
  }>;
}

export interface LedgerAccount extends NamedAccount {
  id: string;
  legal_entity_id: string;
  class: string;
  subclass: string;
  normal_balance: string;
  cash_flow_section: string | null;
  reconcile: boolean;
  active: boolean;
}

export interface JournalDraft {
  id: string;
  business_id: string;
  kind: string;
  entry_date: string;
  description: string;
  lines: Array<{ account_id: string; debit?: number; credit?: number; memo?: string }>;
  status: "submitted" | "approved" | "rejected" | "posted";
  reverses_entry_id: string | null;
  evidence_reference: string;
  prepared_by: string;
  decided_by: string | null;
  decision_note: string | null;
  journal_entry_id: string | null;
  prepared_at: string;
}

export interface PostingEvent {
  id: number;
  business_id: string;
  source_type: string;
  source_id: string;
  source_event: string;
  event_date: string | null;
  status: string;
  attempts: number;
  last_error: string | null;
  journal_entry_id: string | null;
}

export interface JournalLineInput {
  account_id: string;
  debit?: number;
  credit?: number;
  memo?: string;
}

async function rpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await getSupabase().rpc(name, args);
  throwIfError(error);
  return data as T;
}

async function select<T>(table: string, build: (q: ReturnType<ReturnType<typeof getSupabase>["from"]>) => PromiseLike<{ data: unknown; error: unknown }>): Promise<T[]> {
  const { data, error } = await build(getSupabase().from(table));
  throwIfError(error as Parameters<typeof throwIfError>[0]);
  return (data ?? []) as T[];
}

export interface Scope {
  entity: string;
  business?: string | null;
  branch?: string | null;
}

const scopeArgs = (s: Scope) => ({ p_entity: s.entity, p_business: s.business || null, p_branch: s.branch || null });

export const getMyEntities = () => rpc<MyEntities>("ledger_my_entities");
export const getDashboard = (entity: string, business?: string | null) =>
  rpc<Dashboard>("ledger_dashboard", { p_entity: entity, p_business: business || null });
export const getTrialBalance = (s: Scope, from: string, to: string) =>
  rpc<TrialBalance>("ledger_trial_balance", { ...scopeArgs(s), p_from: from, p_to: to });
export const getProfitAndLoss = (s: Scope, from: string, to: string) =>
  rpc<ProfitAndLoss>("ledger_profit_and_loss", { ...scopeArgs(s), p_from: from, p_to: to });
export const getBalanceSheet = (s: Scope, asOf: string) =>
  rpc<BalanceSheet>("ledger_balance_sheet", { ...scopeArgs(s), p_as_of: asOf });
export const getCashFlow = (s: Scope, from: string, to: string) =>
  rpc<CashFlow>("ledger_cash_flow", { ...scopeArgs(s), p_from: from, p_to: to });
export const getSubledger = (s: Scope, kind: SubledgerKind, asOf: string) =>
  rpc<Subledger>("ledger_subledger", { p_entity: s.entity, p_kind: kind, p_as_of: asOf, p_business: s.business || null });
export const getVatWorking = (entity: string, from: string, to: string) =>
  rpc<VatWorking>("ledger_vat_working", { p_entity: entity, p_from: from, p_to: to });
export const getAccountLines = (account: string, from: string, to: string, s?: Partial<Scope>) =>
  rpc<AccountLines>("ledger_account_lines", {
    p_account: account,
    p_from: from,
    p_to: to,
    p_business: s?.business || null,
    p_branch: s?.branch || null,
  });
export const getEntryDetail = (entry: string) => rpc<EntryDetail>("ledger_entry_detail", { p_entry: entry });
export const getInventoryValuation = (business: string, periodStart: string) =>
  rpc<InventoryValuation>("ledger_inventory_valuation", { p_business: business, p_period_start: periodStart });
export const proposeCogs = (business: string, periodStart: string) =>
  rpc<string>("ledger_propose_cogs", { p_business: business, p_period_start: periodStart, p_idempotency_key: `cogs:${business}:${periodStart}` });
export const getClearingReport = (business: string, from: string, to: string) =>
  rpc<ClearingReport>("ledger_clearing_report", { p_business: business, p_from: from, p_to: to });
export const getDailyCash = (business: string, date: string) =>
  rpc<DailyCash>("finance_daily_cash", { p_business: business, p_date: date });
export const recordBankDeposit = (business: string, date: string, amount: number, reference: string) =>
  rpc<string>("record_bank_deposit", {
    p_business: business,
    p_date: date,
    p_amount_halalas: amount,
    p_reference: reference,
    p_idempotency_key: crypto.randomUUID(),
  });
export const logExport = (report: string, entity: string, business: string | null, params: Record<string, unknown>) =>
  rpc<void>("ledger_log_export", { p_report: report, p_entity: entity, p_business: business, p_params: params });

// ------------------------------------------------------------------ journals
export const listDrafts = (status?: JournalDraft["status"]) =>
  select<JournalDraft>("journal_drafts", (q) => {
    const base = q.select("*").order("prepared_at", { ascending: false }).limit(100);
    return status ? base.eq("status", status) : base;
  });
export const prepareJournal = (input: {
  business: string;
  kind: "manual" | "opening" | "adjustment";
  date: string;
  description: string;
  lines: JournalLineInput[];
  evidence: string;
  branch?: string | null;
}) =>
  rpc<string>("ledger_prepare_journal", {
    p_business: input.business,
    p_kind: input.kind,
    p_entry_date: input.date,
    p_description: input.description,
    p_lines: input.lines,
    p_idempotency_key: crypto.randomUUID(),
    p_evidence: input.evidence,
    p_branch: input.branch || null,
  });
export const prepareReversal = (entry: string, reason: string) =>
  rpc<string>("ledger_prepare_reversal", { p_entry: entry, p_reason: reason, p_idempotency_key: `reverse:${entry}` });
export const approveJournal = (draft: string, note: string) => rpc<string>("ledger_approve_journal", { p_draft: draft, p_note: note });
export const rejectJournal = (draft: string, reason: string) => rpc<void>("ledger_reject_journal", { p_draft: draft, p_reason: reason });

// ------------------------------------------------------------------ accounts and settings
export const listAccounts = (entity: string) =>
  select<LedgerAccount>("ledger_accounts", (q) => q.select("*").eq("legal_entity_id", entity).order("code"));
export const listMappings = (entity: string) =>
  select<{ id: string; business_id: string | null; mapping_key: string; account_id: string }>("account_mappings", (q) =>
    q.select("id, business_id, mapping_key, account_id").eq("legal_entity_id", entity).order("mapping_key"),
  );
export const setMapping = (entity: string, business: string | null, key: string, account: string) =>
  rpc<void>("ledger_set_mapping", { p_entity: entity, p_business: business, p_key: key, p_account: account });
export const saveAccount = (entity: string, a: Omit<LedgerAccount, "id" | "legal_entity_id" | "normal_balance">) =>
  rpc<string>("ledger_save_account", {
    p_entity: entity,
    p_code: a.code,
    p_name: a.name,
    p_name_ar: a.name_ar ?? "",
    p_name_ms: a.name_ms ?? "",
    p_class: a.class,
    p_subclass: a.subclass,
    p_cash_flow: a.cash_flow_section,
    p_reconcile: a.reconcile,
    p_active: a.active,
  });
export const saveEntitySettings = (entity: string, vatStatus: string, period: string, startDate: string | null) =>
  rpc<void>("ledger_save_entity_settings", {
    p_entity: entity,
    p_vat_status: vatStatus,
    p_vat_return_period: period,
    p_ledger_start_date: startDate || null,
  });
export const getFinanceSettings = async (business: string) =>
  (
    await select<{ drawer_expense_limit_halalas: number | null; evidence_required_above_halalas: number | null }>("finance_settings", (q) =>
      q.select("drawer_expense_limit_halalas, evidence_required_above_halalas").eq("business_id", business),
    )
  )[0] ?? null;
export const saveFinanceSettings = (business: string, drawerLimit: number | null, evidenceAbove: number | null) =>
  rpc<void>("save_finance_settings", { p_business: business, p_drawer_limit: drawerLimit, p_evidence_above: evidenceAbove });
export const queueHistory = (business: string, from: string) =>
  rpc<number>("ledger_enqueue_history", { p_business: business, p_from: from });

// ------------------------------------------------------------------ periods and queue
export const listPeriods = (entity: string) =>
  select<AccountingPeriod>("accounting_periods", (q) =>
    q.select("*").eq("legal_entity_id", entity).order("period_start", { ascending: false }).limit(24),
  );
export const getChecklist = (period: string) => rpc<PeriodChecklist>("ledger_period_checklist", { p_period: period });
export const closePeriod = (period: string) => rpc<unknown>("ledger_close_period", { p_period: period });
export const requestReopen = (period: string, reason: string) => rpc<string>("ledger_request_reopen", { p_period: period, p_reason: reason });
export const decideReopen = (request: string, approve: boolean, note: string) =>
  rpc<void>("ledger_decide_reopen", { p_request: request, p_approve: approve, p_note: note });
export const listReopenRequests = (periodIds: string[]) =>
  select<{ id: string; period_id: string; reason: string; status: string; requested_by: string; requested_at: string }>(
    "period_reopen_requests",
    (q) =>
      q.select("id, period_id, reason, status, requested_by, requested_at").in("period_id", periodIds).order("requested_at", { ascending: false }).limit(20),
  );
export const listProblemEvents = () =>
  select<PostingEvent>("posting_events", (q) =>
    q.select("id, business_id, source_type, source_id, source_event, event_date, status, attempts, last_error, journal_entry_id")
      .in("status", ["failed", "blocked", "pending"])
      .order("id", { ascending: false })
      .limit(200),
  );
export const retryEvents = (business?: string | null) => rpc<Record<string, number>>("ledger_retry_events", { p_business: business || null });
export const reconcileAccount = (period: string, account: string, statementBalance: number, explanation: string) =>
  rpc<unknown>("ledger_reconcile_account", {
    p_period: period,
    p_account: account,
    p_statement_balance: statementBalance,
    p_explanation: explanation || null,
  });
export const listReconciliations = (period: string) =>
  select<{ account_id: string; ledger_balance_halalas: number; statement_balance_halalas: number; difference_halalas: number; explanation: string | null }>(
    "account_reconciliations",
    (q) => q.select("account_id, ledger_balance_halalas, statement_balance_halalas, difference_halalas, explanation").eq("period_id", period),
  );

// ------------------------------------------------------------------ bank statements
export interface StatementLineInput {
  date: string;
  description: string;
  amount_halalas: number;
  reference: string;
}
/** Small CSV reader for bank statements: date (YYYY-MM-DD), description, amount in SAR (negative = out), reference. */
export function parseStatement(text: string): StatementLineInput[] {
  return text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean)
    .map((line) => line.split(",").map((c) => c.trim().replace(/^"|"$/g, "")))
    .filter((cols) => /^\d{4}-\d{2}-\d{2}$/.test(cols[0] ?? "") && Number.isFinite(Number(cols[2])))
    .map((cols) => ({
      date: cols[0],
      description: cols[1] ?? "",
      amount_halalas: Math.round(Number(cols[2] ?? "0") * 100),
      reference: cols[3] ?? "",
    }));
}
export type StatementSource = "bank" | "hala" | "mada" | "visa" | "other";
export const importStatement = (account: string, source: StatementSource, fileName: string, sha256: string, lines: StatementLineInput[]) =>
  rpc<string>("finance_import_statement", { p_account: account, p_source: source, p_file_name: fileName, p_sha256: sha256, p_lines: lines });
export const listImports = (entity: string) =>
  select<{ id: string; account_id: string; file_name: string; imported_at: string; line_count: number }>("statement_imports", (q) =>
    q.select("id, account_id, file_name, imported_at, line_count").eq("legal_entity_id", entity).order("imported_at", { ascending: false }).limit(20),
  );
export interface StatementSuggestion {
  statement_line_id: string;
  line_no: number;
  value_date: string;
  description: string;
  reference: string;
  amount: number;
  match_status: string;
  matched_line_id: string | null;
  candidates: Array<{ journal_line_id: string; entry_number: string; entry_date: string; description: string }>;
}
export const getStatementSuggestions = async (importId: string) =>
  (await rpc<StatementSuggestion[] | null>("finance_statement_suggestions", { p_import: importId })) ?? [];
export const matchStatementLine = (line: string, journalLine: string | null, ignoreNote: string | null) =>
  rpc<void>("finance_match_statement_line", { p_line: line, p_journal_line: journalLine, p_ignore_note: ignoreNote });

// ------------------------------------------------------------------ expenses
export interface ReviewExpense {
  id: string;
  business_id: string;
  category: string;
  description: string;
  amount_halalas: number;
  vat_halalas: number;
  tax_invoice_ref: string;
  supplier_name: string;
  payment_method: string;
  date_key: string;
  shift_id: string | null;
  approval_status: string;
  evidence_path: string | null;
  created_by: string;
  created_by_name?: string;
}
export const listExpensesToReview = () =>
  select<ReviewExpense>("expenses", (q) =>
    q.select("id, business_id, category, description, amount_halalas, vat_halalas, tax_invoice_ref, supplier_name, payment_method, date_key, shift_id, approval_status, evidence_path, created_by, created_by_name")
      .eq("approval_status", "pending")
      .order("created_at", { ascending: false })
      .limit(200),
  );
export const decideExpense = (expense: string, approve: boolean, note: string) =>
  rpc<void>("decide_expense", { p_expense: expense, p_approve: approve, p_note: note });
export async function uploadExpenseEvidence(expense: ReviewExpense, file: File): Promise<void> {
  const safe = file.name.replace(/[^A-Za-z0-9._-]/g, "_").slice(-80) || "evidence";
  const path = `${expense.business_id}/${expense.id}/${Date.now()}-${safe}`;
  const { error } = await getSupabase().storage.from("finance-evidence").upload(path, file, { upsert: false });
  throwIfError(error);
  await rpc<void>("attach_expense_evidence", { p_expense: expense.id, p_path: path });
}
export async function evidenceUrl(path: string): Promise<string> {
  const { data, error } = await getSupabase().storage.from("finance-evidence").createSignedUrl(path, 120);
  throwIfError(error);
  return data?.signedUrl ?? "";
}

// ------------------------------------------------------------------ investors
export interface InvestorAgreement {
  id: string;
  business_id: string;
  investor_name: string;
  profit_share_basis_points: number | null;
  capital_halalas: number | null;
  starts_on: string | null;
  ends_on: string | null;
  document_reference: string;
  status: string;
  notes: string;
}
export interface DistributionProposal {
  id: string;
  agreement_id: string;
  business_id: string;
  period_from: string;
  period_to: string;
  base_result_halalas: number;
  amount_halalas: number;
  status: string;
  proposed_by: string;
  decided_by: string | null;
}
export const listAgreements = () =>
  select<InvestorAgreement>("investor_agreements", (q) => q.select("*").order("investor_name"));
export const listDistributions = () =>
  select<DistributionProposal>("distribution_proposals", (q) => q.select("*").order("proposed_at", { ascending: false }).limit(50));
export const saveAgreement = (a: Omit<InvestorAgreement, "id"> & { id?: string | null }) =>
  rpc<string>("save_investor_agreement", {
    p_id: a.id ?? null,
    p_business: a.business_id,
    p_investor_name: a.investor_name,
    p_profit_share_bps: a.profit_share_basis_points,
    p_capital_halalas: a.capital_halalas,
    p_starts_on: a.starts_on || null,
    p_ends_on: a.ends_on || null,
    p_document: a.document_reference,
    p_status: a.status,
    p_notes: a.notes,
  });
export const proposeDistribution = (agreement: string, from: string, to: string, amount: number | null) =>
  rpc<string>("propose_distribution", { p_agreement: agreement, p_from: from, p_to: to, p_amount_halalas: amount });
export const decideDistribution = (proposal: string, approve: boolean, note: string) =>
  rpc<void>("decide_distribution", { p_proposal: proposal, p_approve: approve, p_note: note });

// ------------------------------------------------------------------ CSV export
export function toCsv(header: string[], rows: Array<Array<string | number | null | undefined>>): string {
  const cell = (v: string | number | null | undefined) => {
    const text = v === null || v === undefined ? "" : String(v);
    // Neutralise spreadsheet formulas and quote every cell.
    const safe = /^[=+\-@\t\r]/.test(text) && !/^-?\d+(\.\d+)?$/.test(text) ? `'${text}` : text;
    return `"${safe.replace(/"/g, '""')}"`;
  };
  return [header, ...rows].map((r) => r.map(cell).join(",")).join("\r\n");
}

export function downloadCsv(fileName: string, csv: string): void {
  const blob = new Blob(["\ufeff" + csv], { type: "text/csv;charset=utf-8" });
  const link = document.createElement("a");
  link.href = URL.createObjectURL(blob);
  link.download = fileName;
  link.click();
  URL.revokeObjectURL(link.href);
}

/** Halalas as a plain decimal for CSV (no currency symbol, dot separator). */
export const csvAmount = (halalas: number | null | undefined) => (halalas === null || halalas === undefined ? "" : (halalas / 100).toFixed(2));
