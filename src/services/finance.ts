import { listenQuery, type Unsubscribe } from "@/lib/listen";
import { getSupabase, throwIfError } from "@/lib/supabase";
import { toDateKey } from "@/utils/date";
import type { AppUser, AuditLog, DailySummary, Expense } from "@/types";

export function listenExpenses(cb: (rows: Expense[]) => void): Unsubscribe {
  return listenQuery(
    "expenses",
    async () => {
      const { data, error } = await getSupabase().from("expenses").select("*");
      throwIfError(error);
      return (data ?? [])
        .map((row) => ({ id: String(row.id), ...(row as Omit<Expense, "id">) }))
        .sort((a, b) => b.created_at - a.created_at);
    },
    cb,
  );
}

/**
 * Records an expense, its daily-summary effect and its audit entry in one
 * database transaction (record_expense). The idempotency key makes a retried
 * submit safe: the same key never creates a second expense.
 */
export async function createExpense(
  input: Omit<Expense, "id" | "created_at">,
  actor: AppUser,
  idempotencyKey: string = crypto.randomUUID(),
  shiftId: string | null = null,
  tax: { vat_halalas?: number; tax_invoice_ref?: string; supplier_name?: string } = {},
): Promise<void> {
  void actor;
  // Phase 3B: recorded at once (drawer cash has left), approved afterwards in Finance.
  const { error } = await getSupabase().rpc("record_market_expense", {
    p_category: input.category,
    p_description: input.description,
    p_amount_halalas: Math.round(input.amount_halalas),
    p_payment_method: input.payment_method,
    p_date_key: input.date_key,
    p_vat_halalas: Math.round(tax.vat_halalas ?? 0),
    p_tax_invoice_ref: tax.tax_invoice_ref ?? "",
    p_supplier_name: tax.supplier_name ?? "",
    p_idempotency_key: idempotencyKey,
    p_shift_id: shiftId,
  });
  throwIfError(error);
}

export function listenAuditLogs(cb: (rows: AuditLog[]) => void): Unsubscribe {
  return listenQuery(
    "audit_logs",
    async () => {
      const { data, error } = await getSupabase()
        .from("audit_logs")
        .select("*")
        .order("created_at", { ascending: false })
        .limit(200);
      throwIfError(error);
      return (data ?? []).map((row) => ({
        id: String(row.id),
        ...(row as Omit<AuditLog, "id">),
      }));
    },
    cb,
  );
}

export function listenDailySummaries(
  startDate: string,
  endDate: string,
  cb: (rows: DailySummary[]) => void,
): Unsubscribe {
  return listenQuery(
    "daily_summaries",
    async () => {
      const { data, error } = await getSupabase()
        .from("daily_summaries")
        .select("*")
        .gte("date", startDate)
        .lte("date", endDate)
        .order("date", { ascending: true });
      throwIfError(error);
      return (data ?? []).map((row) => ({
        id: String(row.id),
        ...(row as Omit<DailySummary, "id">),
      }));
    },
    cb,
  );
}

export function emptySummary(date = toDateKey()): DailySummary {
  return {
    id: date,
    date,
    total_sales_halalas: 0,
    student_sales_halalas: 0,
    group_sales_halalas: 0,
    cash_sales_halalas: 0,
    card_sales_halalas: 0,
    mobile_sales_halalas: 0,
    mada_sales_halalas: 0,
    apple_pay_sales_halalas: 0,
    refunds_halalas: 0,
    discounts_halalas: 0,
    order_count: 0,
    student_order_count: 0,
    group_order_count: 0,
    expenses_halalas: 0,
    updated_at: Date.now(),
  };
}

/** Report built from source rows (orders, payments, refunds, expenses), owner only. */
export interface FinancialReport {
  from: string;
  to: string;
  pos_sales: {
    orders: number;
    gross_halalas: number;
    discounts_halalas: number;
    net_inc_vat_halalas: number;
    vat_halalas: number;
    net_ex_vat_halalas: number;
  };
  group_orders: {
    completed_orders: number;
    revenue_inc_vat_halalas: number;
    vat_halalas: number;
    reversed_halalas: number;
    reversed_vat_halalas: number;
  };
  refunds: {
    approved_count: number;
    approved_halalas: number;
    vat_halalas: number;
    ex_vat_halalas: number;
    deposit_returns_halalas: number;
    awaiting_settlement_halalas: number;
    pending_count: number;
    pending_halalas: number;
  };
  payments_received: Record<string, number>;
  refunds_paid_out: Record<string, number>;
  cash_received_halalas: number;
  electronic_received_halalas: number;
  expenses: { total_halalas: number; by_category: Record<string, number> };
  purchases: { count: number; total_halalas: number; vat_halalas: number; paid_halalas: number };
  outstanding: {
    group_balance_due_halalas: number;
    customer_deposits_held_halalas: number;
    cancelled_credit_halalas: number;
    supplier_balance_halalas: number;
  };
  net_sales_ex_vat_halalas: number;
  preliminary_operational_estimate_halalas: number;
}

export async function getFinancialReport(from: string, to: string): Promise<FinancialReport> {
  const { data, error } = await getSupabase().rpc("restaurant_financial_report", { p_from: from, p_to: to });
  throwIfError(error);
  return data as FinancialReport;
}

export interface ReconciliationRow {
  business_date: string;
  payment_method: string;
  system_received: number;
  system_refunded: number;
  system_net: number;
  reported_gross: number;
  reported_refunds: number;
  fees: number;
  reported_net: number;
  difference: number | null;
  reports: number;
}

export async function getReconciliation(from: string, to: string): Promise<ReconciliationRow[]> {
  const { data, error } = await getSupabase().rpc("electronic_reconciliation", { p_from: from, p_to: to });
  throwIfError(error);
  return (data ?? []) as ReconciliationRow[];
}

/** Stores the totals printed on a terminal (Hala) or bank settlement report. Never a sale. */
export async function recordSettlementReport(input: {
  source: "terminal" | "bank";
  business_date: string;
  payment_method: string;
  terminal_id: string;
  reported_gross_halalas: number;
  reported_refunds_halalas: number;
  fees_halalas: number;
  reported_net_halalas: number;
  reference: string;
  settlement_date: string;
  notes: string;
  idempotency_key: string;
}): Promise<void> {
  const { error } = await getSupabase().rpc("record_settlement_report", {
    p_source: input.source,
    p_business_date: input.business_date,
    p_payment_method: input.payment_method,
    p_terminal_id: input.terminal_id,
    p_reported_gross_halalas: Math.round(input.reported_gross_halalas),
    p_reported_refunds_halalas: Math.round(input.reported_refunds_halalas),
    p_fees_halalas: Math.round(input.fees_halalas),
    p_reported_net_halalas: Math.round(input.reported_net_halalas),
    p_reference: input.reference,
    p_settlement_date: input.settlement_date || null,
    p_notes: input.notes,
    p_idempotency_key: input.idempotency_key,
  });
  throwIfError(error);
}

// ---------------------------------------------------------------- Finance workspace (Phase 2)

export type ReportStatus = "available" | "no_operations";

export interface BusinessReport extends Partial<FinancialReport> {
  business_id: string;
  status: ReportStatus;
}

/** Full report of one business; needs finance.reports for that business. */
export async function getBusinessReport(businessId: string, from: string, to: string): Promise<BusinessReport> {
  const { data, error } = await getSupabase().rpc("finance_business_report", {
    p_business: businessId,
    p_from: from,
    p_to: to,
  });
  throwIfError(error);
  return data as BusinessReport;
}

export interface FinanceSummary {
  business_id: string;
  status: ReportStatus;
  code?: string;
  name?: string;
  business_type?: string;
  net_sales_ex_vat_halalas?: number;
  vat_halalas?: number;
  refunds_halalas?: number;
  expenses_halalas?: number;
  preliminary_operational_estimate_halalas?: number;
}

/** Totals only (restricted read-only, e.g. investors). */
export async function getFinanceSummary(businessId: string, from: string, to: string): Promise<FinanceSummary> {
  const { data, error } = await getSupabase().rpc("finance_summary", { p_business: businessId, p_from: from, p_to: to });
  throwIfError(error);
  return data as FinanceSummary;
}

export interface ConsolidatedReport {
  from: string;
  to: string;
  businesses: FinanceSummary[];
  total_net_sales_ex_vat_halalas: number;
  total_expenses_halalas: number;
  total_preliminary_estimate_halalas: number;
}

export async function getConsolidatedReport(from: string, to: string): Promise<ConsolidatedReport> {
  const { data, error } = await getSupabase().rpc("finance_consolidated", { p_from: from, p_to: to });
  throwIfError(error);
  return data as ConsolidatedReport;
}
