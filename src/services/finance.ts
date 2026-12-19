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
): Promise<void> {
  const { error } = await getSupabase().rpc("record_expense", {
    p_category: input.category,
    p_description: input.description,
    p_amount_halalas: Math.round(input.amount_halalas),
    p_payment_method: input.payment_method,
    p_date_key: input.date_key,
    p_idempotency_key: idempotencyKey,
  });
  throwIfError(error);
  void actor;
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
