import { listenQuery, type Unsubscribe } from "@/lib/listen";
import { getSupabase, throwIfError } from "@/lib/supabase";
import { toDateKey } from "@/utils/date";
import type {
  AppUser,
  GroupOrder,
  GroupOrderStatus,
  GroupPaymentStatus,
  OrderLine,
  PaymentMethod,
  PaymentRecord,
  StudentOrder,
} from "@/types";

function mapOrder(row: Record<string, unknown>): StudentOrder {
  return {
    id: String(row.id),
    order_number: String(row.order_number),
    type: "student",
    lines: Array.isArray(row.lines) ? (row.lines as OrderLine[]) : [],
    subtotal_halalas: Number(row.subtotal_halalas ?? 0),
    discount_halalas: Number(row.discount_halalas ?? 0),
    total_halalas: Number(row.total_halalas ?? 0),
    payment_method: row.payment_method as PaymentMethod,
    status: row.status as StudentOrder["status"],
    cashier_id: String(row.cashier_id ?? ""),
    cashier_name: String(row.cashier_name ?? ""),
    created_at: Number(row.created_at ?? 0),
    updated_at: Number(row.updated_at ?? 0),
    date_key: String(row.date_key ?? ""),
    vat_amount_halalas: Number(row.vat_amount_halalas ?? 0),
    vat_rate_basis_points: Number(row.vat_rate_basis_points ?? 0),
    subtotal_ex_vat_halalas: Number(row.subtotal_ex_vat_halalas ?? 0),
    total_inc_vat_halalas: Number(row.total_inc_vat_halalas ?? row.total_halalas ?? 0),
    terminal_id: String(row.terminal_id ?? "POS-01"),
    shift_id: row.shift_id ? String(row.shift_id) : "",
    invoice_uuid: row.invoice_uuid ? String(row.invoice_uuid) : "",
    zatca_status: String(row.zatca_status ?? "not_required"),
  };
}

function mapGroup(row: Record<string, unknown>): GroupOrder {
  return {
    id: String(row.id),
    order_number: String(row.order_number),
    type: "group",
    group_name: String(row.group_name ?? ""),
    contact_number: String(row.contact_number ?? ""),
    location: String(row.location ?? ""),
    food_description: String(row.food_description ?? ""),
    lines: Array.isArray(row.lines) ? (row.lines as OrderLine[]) : [],
    quantity: Number(row.quantity ?? 0),
    fulfillment: row.fulfillment as GroupOrder["fulfillment"],
    pickup_time: Number(row.pickup_time ?? 0),
    payment_status: row.payment_status as GroupPaymentStatus,
    status: row.status as GroupOrderStatus,
    total_halalas: Number(row.total_halalas ?? 0),
    paid_halalas: Number(row.paid_halalas ?? 0),
    refunded_halalas: Number(row.refunded_halalas ?? 0),
    balance_halalas: Number(row.balance_halalas ?? 0),
    vat_amount_halalas: Number(row.vat_amount_halalas ?? 0),
    revenue_date: String(row.revenue_date ?? ""),
    cancel_reason: String(row.cancel_reason ?? ""),
    cashier_id: String(row.cashier_id ?? ""),
    cashier_name: String(row.cashier_name ?? ""),
    created_at: Number(row.created_at ?? 0),
    updated_at: Number(row.updated_at ?? 0),
    date_key: String(row.date_key ?? ""),
  };
}

export function listenTodayOrders(cb: (orders: StudentOrder[]) => void): Unsubscribe {
  const today = toDateKey();
  return listenQuery(
    "orders",
    async () => {
      const { data, error } = await getSupabase()
        .from("orders")
        .select("*")
        .eq("date_key", today)
        .order("created_at", { ascending: false });
      throwIfError(error);
      return (data ?? []).map((row) => mapOrder(row as Record<string, unknown>));
    },
    cb,
  );
}

export function listenRecentOrders(cb: (orders: StudentOrder[]) => void): Unsubscribe {
  return listenQuery(
    "orders",
    async () => {
      const { data, error } = await getSupabase()
        .from("orders")
        .select("*")
        .order("created_at", { ascending: false })
        .limit(40);
      throwIfError(error);
      return (data ?? []).map((row) => mapOrder(row as Record<string, unknown>));
    },
    cb,
  );
}

export async function createStudentOrder(input: {
  items: Array<{ menu_id: string; quantity: number }>;
  discount_halalas: number;
  payments: Array<{ method: PaymentMethod; amount_halalas: number; provider?: string; transaction_reference?: string }>;
  actor: AppUser;
  idempotency_key: string;
  terminal_id?: string;
  discount_reason?: string;
}): Promise<StudentOrder> {
  const { data, error } = await getSupabase().rpc("finalize_sale", {
    p_items: input.items,
    p_payments: input.payments.map((pay) => ({
      method: pay.method,
      amount_halalas: Math.round(pay.amount_halalas),
      provider: pay.provider ?? "",
      transaction_reference: pay.transaction_reference ?? "",
    })),
    p_discount_halalas: Math.round(input.discount_halalas),
    p_idempotency_key: input.idempotency_key,
    p_terminal_id: input.terminal_id ?? "POS-01",
    p_discount_reason: input.discount_reason ?? "",
  });
  throwIfError(error);
  if (!data) throw new Error("Could not save order");
  return mapOrder(data as Record<string, unknown>);
}

export function listenGroupOrders(cb: (orders: GroupOrder[]) => void): Unsubscribe {
  return listenQuery(
    "group_orders",
    async () => {
      const { data, error } = await getSupabase().from("group_orders").select("*");
      throwIfError(error);
      return (data ?? [])
        .map((row) => mapGroup(row as Record<string, unknown>))
        .sort((a, b) => a.pickup_time - b.pickup_time);
    },
    cb,
  );
}

/**
 * Creates a group order through the protected database function
 * create_group_order: prices come from the menu, the order number comes from
 * the server counter, and the summary and audit entry are written in the same
 * transaction. Totals sent from the browser are not trusted.
 */
export async function createGroupOrder(input: {
  group_name: string;
  contact_number: string;
  location: string;
  lines: OrderLine[];
  fulfillment: GroupOrder["fulfillment"];
  pickup_time: number;
  deposit_halalas: number;
  deposit_method: PaymentMethod | null;
  deposit_reference: string;
  idempotency_key: string;
}): Promise<GroupOrder> {
  const { data, error } = await getSupabase().rpc("create_group_order", {
    p_group_name: input.group_name,
    p_contact_number: input.contact_number,
    p_location: input.location,
    p_fulfillment: input.fulfillment,
    p_pickup_time: Math.round(input.pickup_time),
    p_items: input.lines.map((line) => ({ menu_id: line.menu_id, quantity: Math.round(line.quantity) })),
    p_payment_status: "not_paid",
    p_idempotency_key: input.idempotency_key,
    p_deposit_halalas: Math.round(input.deposit_halalas),
    p_deposit_method: input.deposit_halalas > 0 ? input.deposit_method : null,
    p_deposit_reference: input.deposit_reference,
  });
  throwIfError(error);
  if (!data) throw new Error("Could not save group order");
  return mapGroup(data as Record<string, unknown>);
}

/** Records a deposit or later payment. Cash needs the caller's open shift. */
export async function recordGroupPayment(input: {
  order: GroupOrder;
  amount_halalas: number;
  method: PaymentMethod;
  reference: string;
  idempotency_key: string;
}): Promise<void> {
  const { error } = await getSupabase().rpc("record_group_payment", {
    p_group_order_id: input.order.id,
    p_amount_halalas: Math.round(input.amount_halalas),
    p_method: input.method,
    p_reference: input.reference,
    p_idempotency_key: input.idempotency_key,
  });
  throwIfError(error);
}

/** A refundable security deposit: held as a liability, never revenue and never VAT (Phase 3B). */
export async function recordSecurityDeposit(order: GroupOrder, amountHalalas: number, method: PaymentMethod, reference: string, idempotencyKey: string): Promise<void> {
  const { error } = await getSupabase().rpc("record_security_deposit", {
    p_group_order_id: order.id,
    p_amount_halalas: Math.round(amountHalalas),
    p_method: method,
    p_reference: reference,
    p_idempotency_key: idempotencyKey,
  });
  throwIfError(error);
}

/** Returns all or part of the security deposit held (refund approval permission). */
export async function returnSecurityDeposit(order: GroupOrder, amountHalalas: number, method: PaymentMethod, reason: string, idempotencyKey: string): Promise<void> {
  const { error } = await getSupabase().rpc("return_security_deposit", {
    p_group_order_id: order.id,
    p_amount_halalas: Math.round(amountHalalas),
    p_method: method,
    p_reason: reason,
    p_idempotency_key: idempotencyKey,
  });
  throwIfError(error);
}

/** Marks the order fulfilled; revenue is recognised on this date (once). */
export async function completeGroupOrder(order: GroupOrder): Promise<void> {
  const { error } = await getSupabase().rpc("complete_group_order", { p_group_order_id: order.id });
  throwIfError(error);
}

/** Cancels a pending order. Money received stays as credit until refunded. */
export async function cancelGroupOrder(order: GroupOrder, reason: string): Promise<void> {
  const { error } = await getSupabase().rpc("cancel_group_order", { p_group_order_id: order.id, p_reason: reason });
  throwIfError(error);
}

export async function listGroupPayments(groupOrderId: string): Promise<PaymentRecord[]> {
  const { data, error } = await getSupabase()
    .from("payments")
    .select("*")
    .eq("group_order_id", groupOrderId)
    .order("created_at", { ascending: true });
  throwIfError(error);
  return (data ?? []).map((row) => ({
    id: String(row.id),
    amount_halalas: Number(row.amount_halalas ?? 0),
    payment_method: row.payment_method as PaymentMethod,
    direction: (row.direction ?? "in") as PaymentRecord["direction"],
    kind: (row.kind ?? "sale") as PaymentRecord["kind"],
    transaction_reference: String(row.transaction_reference ?? ""),
    recorded_by_name: String(row.recorded_by_name ?? ""),
    business_date: String(row.business_date ?? ""),
    created_at: Number(row.created_at ?? 0),
  }));
}
