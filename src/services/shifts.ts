import { getSupabase, throwIfError } from "@/lib/supabase";

export type ShiftStatus = "open" | "closed" | "reviewed";

export interface Shift {
  id: string;
  cashier_id: string;
  cashier_name: string;
  terminal_id: string;
  opened_at: number;
  opening_cash_halalas: number;
  closed_at: number | null;
  expected_cash_halalas: number | null;
  actual_cash_halalas: number | null;
  cash_difference_halalas: number | null;
  status: ShiftStatus;
  closing_note: string;
  cash_sales_halalas: number | null;
  cash_group_payments_halalas: number | null;
  cash_in_halalas: number | null;
  cash_refunds_halalas: number | null;
  cash_expenses_halalas: number | null;
  cash_out_halalas: number | null;
  electronic_halalas: number | null;
  review_note: string;
  reviewed_at: number | null;
}

export interface CashMovement {
  id: string;
  shift_id: string;
  amount_halalas: number;
  type: "cash_in" | "cash_out";
  reason: string;
  created_by_name: string;
  created_at: number;
}

function num(value: unknown): number | null {
  return value == null ? null : Number(value);
}

function mapShift(row: Record<string, unknown>): Shift {
  return {
    id: String(row.id),
    cashier_id: String(row.cashier_id),
    cashier_name: String(row.cashier_name ?? ""),
    terminal_id: String(row.terminal_id ?? "POS-01"),
    opened_at: Number(row.opened_at ?? 0),
    opening_cash_halalas: Number(row.opening_cash_halalas ?? 0),
    closed_at: num(row.closed_at),
    expected_cash_halalas: num(row.expected_cash_halalas),
    actual_cash_halalas: num(row.actual_cash_halalas),
    cash_difference_halalas: num(row.cash_difference_halalas),
    status: row.status as ShiftStatus,
    closing_note: String(row.closing_note ?? ""),
    cash_sales_halalas: num(row.cash_sales_halalas),
    cash_group_payments_halalas: num(row.cash_group_payments_halalas),
    cash_in_halalas: num(row.cash_in_halalas),
    cash_refunds_halalas: num(row.cash_refunds_halalas),
    cash_expenses_halalas: num(row.cash_expenses_halalas),
    cash_out_halalas: num(row.cash_out_halalas),
    electronic_halalas: num(row.electronic_halalas),
    review_note: String(row.review_note ?? ""),
    reviewed_at: num(row.reviewed_at),
  };
}

export async function getOpenShift(cashierId: string): Promise<Shift | null> {
  const { data, error } = await getSupabase()
    .from("shifts")
    .select("*")
    .eq("cashier_id", cashierId)
    .eq("status", "open")
    .order("opened_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  throwIfError(error);
  return data ? mapShift(data as Record<string, unknown>) : null;
}

export async function listShifts(): Promise<Shift[]> {
  const { data, error } = await getSupabase()
    .from("shifts")
    .select("*")
    .order("opened_at", { ascending: false })
    .limit(50);
  throwIfError(error);
  return (data ?? []).map((row) => mapShift(row as Record<string, unknown>));
}

export async function listCashMovements(shiftId: string): Promise<CashMovement[]> {
  const { data, error } = await getSupabase()
    .from("cash_movements")
    .select("*")
    .eq("shift_id", shiftId)
    .order("created_at", { ascending: false });
  throwIfError(error);
  return (data ?? []).map((row) => ({
    id: String(row.id),
    shift_id: String(row.shift_id),
    amount_halalas: Number(row.amount_halalas),
    type: row.type as CashMovement["type"],
    reason: String(row.reason ?? ""),
    created_by_name: String(row.created_by_name ?? ""),
    created_at: Number(row.created_at ?? 0),
  }));
}

export async function openShift(openingCashHalalas: number, terminalId = "POS-01"): Promise<string> {
  const { data, error } = await getSupabase().rpc("open_shift", {
    p_opening_cash_halalas: Math.round(openingCashHalalas),
    p_terminal_id: terminalId,
  });
  throwIfError(error);
  return String(data);
}

export async function closeShift(actualCashHalalas: number, note: string): Promise<void> {
  const { error } = await getSupabase().rpc("close_shift", {
    p_actual_cash_halalas: Math.round(actualCashHalalas),
    p_note: note,
  });
  throwIfError(error);
}

export type TransferAccount = "safe" | "bank" | "owner_capital" | "owner_drawings";

/** Cash into or out of the drawer; `account` says where it comes from or goes (Phase 3B ledger). */
export async function recordCashMovement(
  type: "cash_in" | "cash_out",
  amountHalalas: number,
  reason: string,
  account: TransferAccount = "safe",
): Promise<void> {
  const { error } = await getSupabase().rpc("record_cash_transfer", {
    p_type: type,
    p_amount_halalas: Math.round(amountHalalas),
    p_reason: reason,
    p_transfer_account: account,
  });
  throwIfError(error);
}

export async function listOpenShifts(): Promise<Shift[]> {
  const { data, error } = await getSupabase()
    .from("shifts")
    .select("*")
    .eq("status", "open")
    .order("opened_at", { ascending: false });
  throwIfError(error);
  return (data ?? []).map((row) => mapShift(row as Record<string, unknown>));
}

/** Owner sign-off on a closed shift. A cash difference needs a note. */
export async function reviewShift(shiftId: string, note: string): Promise<void> {
  const { error } = await getSupabase().rpc("review_shift", { p_shift_id: shiftId, p_note: note });
  throwIfError(error);
}
