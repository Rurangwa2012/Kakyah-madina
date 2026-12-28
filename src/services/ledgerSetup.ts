import { getSupabase, throwIfError } from "@/lib/supabase";

/**
 * Phase 3C: ledger activation, opening balances, owner transactions, cutoff checks, reconciliation
 * evidence and supplier credit notes. Every call is checked again by the database function it calls.
 */

async function rpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await getSupabase().rpc(name, args);
  throwIfError(error);
  return data as T;
}

export interface ActivationCheck {
  code: string;
  ok: boolean;
  count?: number;
  by?: string | null;
  at?: string | null;
}

export interface ActivationChecklist {
  legal_entity_id: string;
  active: boolean;
  activated_at: string | null;
  checks: ActivationCheck[];
  ready_for_review: boolean;
  ready: boolean;
}

export const getActivationChecklist = (entity: string) => rpc<ActivationChecklist>("ledger_activation_checklist", { p_entity: entity });
export const verifyActivation = (entity: string, note: string) => rpc<string>("ledger_verify_activation", { p_entity: entity, p_note: note });
export const activateLedger = (entity: string) => rpc<{ active: boolean; queued?: number }>("ledger_activate_entity", { p_entity: entity });

export interface CutoffSummaryRow {
  source: string;
  status: string;
  records: number;
  amount: number;
}

export interface CutoffReport {
  from: string;
  to: string;
  summary: CutoffSummaryRow[];
  not_queued: number;
  missing: Array<{ source: string; id: string; date: string; amount: number; reference: string | null }>;
}

export const getCutoffReport = (business: string, from: string, to: string) =>
  rpc<CutoffReport>("ledger_cutoff_report", { p_business: business, p_from: from, p_to: to });

export const OPENING_CATEGORIES = [
  "cash_safe",
  "bank",
  "card_settlement_outstanding",
  "customer_advance",
  "customer_debt",
  "supplier_balance",
  "inventory",
  "equipment",
  "accumulated_depreciation",
  "vat_output_payable",
  "vat_input_recoverable",
  "owner_capital",
  "owner_loan",
  "other",
] as const;
export type OpeningCategory = (typeof OPENING_CATEGORIES)[number];

export interface OpeningItem {
  id: string;
  category: OpeningCategory;
  amount_halalas: number;
  vat_declared_halalas: number;
  payment_method: string | null;
  group_order_id: string | null;
  supplier_id: string | null;
  account_id: string | null;
  side: "debit" | "credit" | null;
  evidence_reference: string;
  description: string;
}

export interface OpeningPreview {
  items: OpeningItem[];
  lines: Array<{ account_id: string | null; code: string | null; name: string; name_ar?: string | null; name_ms?: string | null; debit?: number; credit?: number; memo?: string }>;
  missing_accounts: number;
  total_debit: number;
  total_credit: number;
  draft: { id: string; status: string } | null;
}

export interface OpeningItemInput {
  business: string;
  category: OpeningCategory;
  amount_halalas: number;
  evidence: string;
  description?: string;
  vat_declared_halalas?: number;
  payment_method?: string | null;
  group_order_id?: string | null;
  supplier_id?: string | null;
  account_id?: string | null;
  side?: "debit" | "credit" | null;
}

export const saveOpeningItem = (i: OpeningItemInput) =>
  rpc<string>("ledger_opening_save_item", {
    p_business: i.business,
    p_category: i.category,
    p_amount_halalas: Math.round(i.amount_halalas),
    p_evidence: i.evidence,
    p_description: i.description ?? "",
    p_vat_declared: Math.round(i.vat_declared_halalas ?? 0),
    p_payment_method: i.payment_method || null,
    p_group_order: i.group_order_id || null,
    p_supplier: i.supplier_id || null,
    p_account: i.account_id || null,
    p_side: i.side || null,
  });
export const removeOpeningItem = (id: string) => rpc<void>("ledger_opening_remove_item", { p_item: id });
export const getOpeningPreview = (business: string) => rpc<OpeningPreview>("ledger_opening_preview", { p_business: business });
export const prepareOpening = (business: string, key: string) =>
  rpc<string>("ledger_opening_prepare", { p_business: business, p_idempotency_key: key });

export const OWNER_KINDS = ["capital_contribution", "drawing", "reimbursement", "loan_from_owner", "loan_repayment", "other_payment"] as const;
export type OwnerKind = (typeof OWNER_KINDS)[number];

export interface OwnerTransaction {
  id: string;
  business_id: string;
  kind: OwnerKind;
  owner_name: string;
  amount_halalas: number;
  money_account: "safe" | "bank";
  occurred_on: string;
  description: string;
  evidence_reference: string;
  expense_category: string | null;
  vat_halalas: number;
  status: "pending" | "approved" | "rejected";
  recorded_by: string;
  decision_note: string | null;
}

export interface OwnerTransactionInput {
  business: string;
  kind: OwnerKind;
  owner_name: string;
  amount_halalas: number;
  money_account: "safe" | "bank";
  occurred_on: string;
  description: string;
  evidence: string;
  expense_category?: string | null;
  vat_halalas?: number;
  tax_invoice_ref?: string;
  account_id?: string | null;
  idempotency_key: string;
}

export async function listOwnerTransactions(business: string): Promise<OwnerTransaction[]> {
  const { data, error } = await getSupabase()
    .from("owner_transactions")
    .select("id, business_id, kind, owner_name, amount_halalas, money_account, occurred_on, description, evidence_reference, expense_category, vat_halalas, status, recorded_by, decision_note")
    .eq("business_id", business)
    .order("recorded_at", { ascending: false })
    .limit(200);
  throwIfError(error);
  return (data ?? []) as OwnerTransaction[];
}

export const recordOwnerTransaction = (i: OwnerTransactionInput) =>
  rpc<string>("record_owner_transaction", {
    p_business: i.business,
    p_kind: i.kind,
    p_owner_name: i.owner_name,
    p_amount_halalas: Math.round(i.amount_halalas),
    p_money_account: i.money_account,
    p_occurred_on: i.occurred_on,
    p_description: i.description,
    p_evidence: i.evidence,
    p_expense_category: i.expense_category || null,
    p_vat_halalas: Math.round(i.vat_halalas ?? 0),
    p_tax_invoice_ref: i.tax_invoice_ref ?? "",
    p_account: i.account_id || null,
    p_idempotency_key: i.idempotency_key,
  });
export const decideOwnerTransaction = (id: string, approve: boolean, note: string) =>
  rpc<void>("decide_owner_transaction", { p_id: id, p_approve: approve, p_note: note });

export interface UnsettledPayment {
  payment_id: string;
  business_date: string;
  method: string;
  amount: number;
  reference: string | null;
}

export type ReconciliationItemKind = "outstanding_settlement" | "deposit_in_transit" | "unpresented_payment" | "pending_correction";

export interface ReconciliationItemInput {
  kind: ReconciliationItemKind;
  amount_halalas: number;
  payment_ids?: string[];
  journal_line_ids?: string[];
  journal_draft_id?: string;
  evidence_reference?: string;
  note?: string;
}

export const listUnsettledPayments = (period: string, account: string) =>
  rpc<UnsettledPayment[]>("ledger_unsettled_payments", { p_period: period, p_account: account });
export const reconcileWithItems = (period: string, account: string, statementBalance: number, items: ReconciliationItemInput[], explanation: string) =>
  rpc<{ ledger_balance: number; statement_balance: number; explained: number; unexplained: number }>("ledger_reconcile_account_items", {
    p_period: period,
    p_account: account,
    p_statement_balance: statementBalance,
    p_items: items,
    p_explanation: explanation || null,
  });

export interface CreditNoteInput {
  supplier_id: string;
  purchase_id: string | null;
  date: string;
  amount_halalas: number;
  vat_halalas: number;
  supplier_reference: string;
  reason: string;
  idempotency_key: string;
}

export const recordSupplierCreditNote = (i: CreditNoteInput) =>
  rpc<string>("record_supplier_credit_note", {
    p_supplier: i.supplier_id,
    p_purchase: i.purchase_id,
    p_date: i.date,
    p_amount_halalas: Math.round(i.amount_halalas),
    p_vat_halalas: Math.round(i.vat_halalas),
    p_supplier_reference: i.supplier_reference,
    p_reason: i.reason,
    p_idempotency_key: i.idempotency_key,
  });
export const paySupplierFromDrawer = (purchase: string, amount: number, reference: string, key: string) =>
  rpc<string>("pay_supplier_from_drawer", {
    p_purchase_id: purchase,
    p_amount_halalas: Math.round(amount),
    p_reference: reference,
    p_idempotency_key: key,
  });
