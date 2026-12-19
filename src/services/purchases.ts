import { getSupabase, throwIfError } from "@/lib/supabase";
import type { PaymentMethod } from "@/types";

export interface Supplier {
  id: string;
  name: string;
  contact: string;
  phone: string;
  notes: string;
  active: boolean;
}

export async function listSuppliers(): Promise<Supplier[]> {
  const { data, error } = await getSupabase().from("suppliers").select("*").order("name");
  throwIfError(error);
  return (data ?? []).map((row) => ({
    id: String(row.id),
    name: String(row.name),
    contact: String(row.contact ?? ""),
    phone: String(row.phone ?? ""),
    notes: String(row.notes ?? ""),
    active: row.active !== false,
  }));
}

export async function saveSupplier(input: { id?: string; name: string; contact: string; phone: string; notes: string }): Promise<void> {
  const { error } = await getSupabase().from("suppliers").upsert({
    id: input.id || crypto.randomUUID(),
    name: input.name,
    contact: input.contact,
    phone: input.phone,
    notes: input.notes,
    active: true,
  });
  throwIfError(error);
}

export interface PurchaseLineInput {
  inventory_id: string;
  quantity: number;
  unit_cost_halalas: number;
}

export interface Purchase {
  id: string;
  purchase_number: string;
  supplier_id: string;
  date_key: string;
  subtotal_halalas: number;
  vat_halalas: number;
  total_halalas: number;
  paid_halalas: number;
  payment_status: string;
  invoice_reference: string;
  created_at: number;
}

export interface SupplierBalance {
  supplier_id: string;
  supplier_name: string;
  purchases_halalas: number;
  paid_halalas: number;
  balance_halalas: number;
}

/**
 * Records a purchase, its lines, the stock received and an optional payment in one
 * database transaction (create_purchase). A purchase is stock, not an expense.
 */
export async function createPurchase(input: {
  supplier_id: string;
  lines: PurchaseLineInput[];
  vat_halalas: number;
  invoice_reference: string;
  paid_halalas: number;
  payment_method: PaymentMethod | null;
  idempotency_key: string;
}): Promise<void> {
  const { error } = await getSupabase().rpc("create_purchase", {
    p_supplier_id: input.supplier_id,
    p_items: input.lines.map((line) => ({
      inventory_id: line.inventory_id,
      quantity: Number(line.quantity),
      unit_cost_halalas: Math.round(line.unit_cost_halalas),
    })),
    p_vat_halalas: Math.round(input.vat_halalas),
    p_invoice_reference: input.invoice_reference,
    p_notes: "",
    p_paid_halalas: Math.round(input.paid_halalas),
    p_payment_method: input.paid_halalas > 0 ? input.payment_method : null,
    p_idempotency_key: input.idempotency_key,
  });
  throwIfError(error);
}

export async function listPurchases(): Promise<Purchase[]> {
  const { data, error } = await getSupabase()
    .from("purchases")
    .select("*")
    .order("created_at", { ascending: false })
    .limit(50);
  throwIfError(error);
  return (data ?? []).map((row) => ({
    id: String(row.id),
    purchase_number: String(row.purchase_number),
    supplier_id: String(row.supplier_id ?? ""),
    date_key: String(row.date_key ?? ""),
    subtotal_halalas: Number(row.subtotal_halalas ?? 0),
    vat_halalas: Number(row.vat_halalas ?? 0),
    total_halalas: Number(row.total_halalas ?? 0),
    paid_halalas: Number(row.paid_halalas ?? 0),
    payment_status: String(row.payment_status ?? "unpaid"),
    invoice_reference: String(row.invoice_reference ?? ""),
    created_at: Number(row.created_at ?? 0),
  }));
}

export async function recordSupplierPayment(input: {
  purchase_id: string;
  amount_halalas: number;
  method: PaymentMethod;
  reference: string;
  idempotency_key: string;
}): Promise<void> {
  const { error } = await getSupabase().rpc("record_supplier_payment", {
    p_purchase_id: input.purchase_id,
    p_amount_halalas: Math.round(input.amount_halalas),
    p_method: input.method,
    p_reference: input.reference,
    p_idempotency_key: input.idempotency_key,
  });
  throwIfError(error);
}

export async function listSupplierBalances(): Promise<SupplierBalance[]> {
  const { data, error } = await getSupabase().rpc("supplier_balances");
  throwIfError(error);
  return ((data ?? []) as Record<string, unknown>[]).map((row) => ({
    supplier_id: String(row.supplier_id),
    supplier_name: String(row.supplier_name ?? ""),
    purchases_halalas: Number(row.purchases_halalas ?? 0),
    paid_halalas: Number(row.paid_halalas ?? 0),
    balance_halalas: Number(row.balance_halalas ?? 0),
  }));
}
