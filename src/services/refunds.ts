import { listenQuery, type Unsubscribe } from "@/lib/listen";
import { getSupabase, throwIfError } from "@/lib/supabase";
import type { PaymentMethod, Refund, RefundReason } from "@/types";

function embeddedNumber(value: unknown): string {
  const row = Array.isArray(value) ? value[0] : value;
  return row && typeof row === "object" ? String((row as { order_number?: unknown }).order_number ?? "") : "";
}

function mapRefund(row: Record<string, unknown>): Refund {
  return {
    id: String(row.id),
    order_number: embeddedNumber(row.orders) || embeddedNumber(row.group_orders),
    refund_number: String(row.refund_number),
    original_order_id: row.original_order_id ? String(row.original_order_id) : null,
    group_order_id: row.group_order_id ? String(row.group_order_id) : null,
    amount_halalas: Number(row.amount_halalas ?? 0),
    vat_amount_halalas: Number(row.vat_amount_halalas ?? 0),
    ex_vat_halalas: Number(row.ex_vat_halalas ?? 0),
    revenue_reversal: row.revenue_reversal !== false,
    reason_code: String(row.reason_code ?? "other"),
    reason_note: String(row.reason_note ?? ""),
    payment_method: row.payment_method as PaymentMethod,
    status: row.status as Refund["status"],
    settlement_status: (row.settlement_status ?? "none") as Refund["settlement_status"],
    requested_by_name: String(row.requested_by_name ?? ""),
    rejection_reason: String(row.rejection_reason ?? ""),
    settlement_reference: String(row.settlement_reference ?? ""),
    business_date: String(row.business_date ?? ""),
    created_at: Number(row.created_at ?? 0),
    approved_at: row.approved_at == null ? null : Number(row.approved_at),
    settled_at: row.settled_at == null ? null : Number(row.settled_at),
  };
}

export function listenRefunds(cb: (rows: Refund[]) => void): Unsubscribe {
  return listenQuery(
    "refunds",
    async () => {
      const { data, error } = await getSupabase()
        .from("refunds")
        .select("*, orders(order_number), group_orders(order_number)")
        .order("created_at", { ascending: false })
        .limit(100);
      throwIfError(error);
      return (data ?? []).map((row) => mapRefund(row as Record<string, unknown>));
    },
    cb,
  );
}

export interface RefundRequest {
  orderId?: string;
  groupOrderId?: string;
  amountHalalas: number;
  reason: RefundReason;
  note: string;
  method: PaymentMethod;
  idempotencyKey: string;
}

/**
 * Asks for a refund. A cashier's request waits for the owner; an owner's request is
 * approved in the same call. The database caps refunds at what is still refundable.
 */
export async function requestRefund(input: RefundRequest): Promise<string> {
  const common = {
    p_amount_halalas: Math.round(input.amountHalalas),
    p_reason_code: input.reason,
    p_reason_note: input.note,
    p_payment_method: input.method,
    p_idempotency_key: input.idempotencyKey,
  };
  const { data, error } = input.groupOrderId
    ? await getSupabase().rpc("create_group_refund", { p_group_order_id: input.groupOrderId, ...common })
    : await getSupabase().rpc("create_refund", { p_order_id: input.orderId, ...common });
  throwIfError(error);
  return String(data);
}

export async function approveRefund(refundId: string): Promise<void> {
  const { error } = await getSupabase().rpc("approve_refund", { p_refund_id: refundId });
  throwIfError(error);
}

export async function rejectRefund(refundId: string, reason: string): Promise<void> {
  const { error } = await getSupabase().rpc("reject_refund", { p_refund_id: refundId, p_reason: reason });
  throwIfError(error);
}

/** Cash: pays it from the caller's open shift. Cards: records the terminal/bank reference. */
export async function confirmRefundSettlement(refundId: string, reference: string): Promise<void> {
  const { error } = await getSupabase().rpc("confirm_refund_settlement", {
    p_refund_id: refundId,
    p_reference: reference,
  });
  throwIfError(error);
}
