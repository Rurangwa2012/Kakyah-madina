import { beforeAll, describe, expect, it } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { adminClient, anonClient, assertLocal, ensureUser, env, signedIn, uniq } from "./helpers";

// Phase 1B financial-integrity tests through the real Supabase APIs, including truly
// concurrent requests (Promise.all over separate HTTP calls) and the /api/receipts route.
// Uses its own cashier so it can run in parallel with the Phase 1A file.

type Session = { client: SupabaseClient; token: string; id: string };
let owner: Session;
let cashier: Session;
let menuId = "";
const run = uniq();
const admin = () => adminClient();

async function sell(key: string, quantity: number, method = "cash") {
  const { data, error } = await cashier.client.rpc("finalize_sale", {
    p_items: [{ menu_id: menuId, quantity }],
    p_payments: [{ method, amount_halalas: 2000 * quantity }],
    p_discount_halalas: 0,
    p_idempotency_key: key,
    p_terminal_id: "POS-01",
    p_discount_reason: "",
  });
  if (error) throw error;
  return data as { id: string; order_number: string; vat_amount_halalas: number };
}

function requestRefund(client: SupabaseClient, orderId: string, amount: number, key: string, method = "cash") {
  return client.rpc("create_refund", {
    p_order_id: orderId,
    p_amount_halalas: amount,
    p_reason_code: "quality",
    p_reason_note: "integration test",
    p_payment_method: method,
    p_idempotency_key: key,
  });
}

beforeAll(async () => {
  assertLocal();
  await ensureUser("owner@kakyah.test", { role: "owner", active: true, name: "Synthetic Owner" });
  await ensureUser("cashier1b@kakyah.test", { role: "cashier", active: true, name: "Synthetic Cashier 1B" });
  const { data: menu, error } = await admin()
    .from("menu")
    .insert({ name: `Synthetic 1B Nasi ${run}`, price_halalas: 2000, available: true })
    .select("id")
    .single();
  if (error) throw error;
  menuId = menu.id;
  owner = await signedIn("owner@kakyah.test");
  cashier = await signedIn("cashier1b@kakyah.test");
  // start from a clean drawer for this cashier
  await admin().from("shifts").select("id").eq("cashier_id", cashier.id).eq("status", "open").then(async ({ data }) => {
    if (data?.length) await cashier.client.rpc("close_shift", { p_actual_cash_halalas: 0, p_note: "test reset" });
  });
  const { error: shiftError } = await cashier.client.rpc("open_shift", { p_opening_cash_halalas: 10000, p_terminal_id: "POS-01" });
  if (shiftError) throw shiftError;
});

describe("Phase 1B refunds under retries and concurrency", () => {
  it("five simultaneous copies of one refund request create one refund", async () => {
    const sale = await sell(`1b-dup-${run}`, 2);
    const key = `1b-dup-refund-${run}`;
    const results = await Promise.all(Array.from({ length: 5 }, () => requestRefund(cashier.client, sale.id, 1000, key)));
    expect(results.map((r) => r.error)).toEqual([null, null, null, null, null]);
    expect(new Set(results.map((r) => r.data)).size).toBe(1);
    const { data } = await admin().from("refunds").select("id").eq("original_order_id", sale.id);
    expect(data).toHaveLength(1);
  });

  it("simultaneous different requests can never exceed what was paid", async () => {
    const sale = await sell(`1b-race-${run}`, 1);
    const results = await Promise.all(
      [1, 2, 3].map((n) => requestRefund(cashier.client, sale.id, 1000, `1b-race-refund-${run}-${n}`)),
    );
    expect(results.filter((r) => r.error === null)).toHaveLength(2);
    const { data } = await admin().from("refunds").select("amount_halalas").eq("original_order_id", sale.id);
    expect((data ?? []).reduce((sum, row) => sum + row.amount_halalas, 0)).toBe(2000);
  });

  it("five simultaneous owner approvals pay the refund exactly once", async () => {
    const sale = await sell(`1b-approve-${run}`, 2);
    const { data: refundId } = await requestRefund(cashier.client, sale.id, 1500, `1b-approve-refund-${run}`);
    const results = await Promise.all(
      Array.from({ length: 5 }, () => owner.client.rpc("approve_refund", { p_refund_id: refundId })),
    );
    expect(results.map((r) => r.error)).toEqual([null, null, null, null, null]);
    const { data: refund } = await admin().from("refunds").select("*").eq("id", refundId).single();
    expect(refund.status).toBe("approved");
    expect(refund.settlement_status).toBe("settled");
    const { data: payouts } = await admin().from("payments").select("id, shift_id").eq("refund_id", refundId);
    expect(payouts).toHaveLength(1);
    const { data: order } = await admin().from("orders").select("status").eq("id", sale.id).single();
    expect(order?.status).toBe("partially_refunded");
  });

  it("a cashier cannot approve or reject; the owner rejects with a reason", async () => {
    const sale = await sell(`1b-reject-${run}`, 1);
    const { data: refundId } = await requestRefund(cashier.client, sale.id, 500, `1b-reject-refund-${run}`);
    expect((await cashier.client.rpc("approve_refund", { p_refund_id: refundId })).error).not.toBeNull();
    expect((await cashier.client.rpc("reject_refund", { p_refund_id: refundId, p_reason: "no" })).error).not.toBeNull();
    expect((await owner.client.rpc("reject_refund", { p_refund_id: refundId, p_reason: "item was fine" })).error).toBeNull();
    const { data } = await admin().from("refunds").select("status, rejection_reason").eq("id", refundId).single();
    expect(data).toEqual({ status: "rejected", rejection_reason: "item was fine" });
  });

  it("a card refund is not settled until the terminal reference is confirmed", async () => {
    const sale = await sell(`1b-card-${run}`, 1, "visa");
    const { data: refundId, error } = await requestRefund(owner.client, sale.id, 2000, `1b-card-refund-${run}`, "visa");
    expect(error).toBeNull();
    const before = await admin().from("refunds").select("settlement_status").eq("id", refundId).single();
    expect(before.data?.settlement_status).toBe("pending_confirmation");
    expect((await admin().from("payments").select("id").eq("refund_id", refundId)).data).toHaveLength(0);
    expect((await cashier.client.rpc("confirm_refund_settlement", { p_refund_id: refundId, p_reference: "" })).error).not.toBeNull();
    expect((await cashier.client.rpc("confirm_refund_settlement", { p_refund_id: refundId, p_reference: `HALA-${run}` })).error).toBeNull();
    const after = await admin().from("refunds").select("settlement_status").eq("id", refundId).single();
    expect(after.data?.settlement_status).toBe("settled");
  });

  describe.skipIf(!env.appUrl)("credit note receipts", () => {
    const post = (token: string, body: unknown) =>
      fetch(`${env.appUrl}/api/receipts`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });

    it("stores a credit note only for an approved refund, once", async () => {
      const sale = await sell(`1b-cn-${run}`, 1);
      const { data: refundId } = await requestRefund(cashier.client, sale.id, 700, `1b-cn-refund-${run}`);
      const { data: pending } = await admin().from("refunds").select("refund_number").eq("id", refundId).single();
      const html = `<p>credit note ${pending!.refund_number}</p>`;
      expect((await post(cashier.token, { orderNumber: pending!.refund_number, kind: "refund", html })).status).toBe(404);
      await owner.client.rpc("approve_refund", { p_refund_id: refundId });
      expect((await post(cashier.token, { orderNumber: pending!.refund_number, kind: "refund", html })).status).toBe(200);
      const again = await post(cashier.token, { orderNumber: pending!.refund_number, kind: "refund", html: "<p>tampered note</p>" });
      expect(await again.json()).toMatchObject({ existing: true, stored: false });
    });
  });
});

describe("Phase 1B group orders", () => {
  let groupId = "";

  it("records a deposit with the order and keeps payment apart from fulfilment", async () => {
    const { data, error } = await cashier.client.rpc("create_group_order", {
      p_group_name: `Synthetic 1B group ${run}`,
      p_contact_number: "0500000000",
      p_location: "Hotel",
      p_fulfillment: "pickup",
      p_pickup_time: Date.now(),
      p_items: [{ menu_id: menuId, quantity: 5 }],
      p_payment_status: "not_paid",
      p_idempotency_key: `1b-group-${run}`,
      p_deposit_halalas: 3000,
      p_deposit_method: "cash",
      p_deposit_reference: "",
    });
    expect(error).toBeNull();
    const group = data as { id: string; status: string; payment_status: string; paid_halalas: number; balance_halalas: number };
    groupId = group.id;
    expect([group.status, group.payment_status, group.paid_halalas, group.balance_halalas]).toEqual(["pending", "partially_paid", 3000, 7000]);
  });

  it("simultaneous copies of one payment are recorded once; overpayment is refused", async () => {
    const pay = (key: string, amount: number) =>
      cashier.client.rpc("record_group_payment", {
        p_group_order_id: groupId,
        p_amount_halalas: amount,
        p_method: "mada",
        p_reference: "HALA-G",
        p_idempotency_key: key,
      });
    await Promise.all(Array.from({ length: 4 }, () => pay(`1b-gpay-${run}`, 4000)));
    const over = await Promise.all([pay(`1b-gpay-${run}-a`, 3000), pay(`1b-gpay-${run}-b`, 3000)]);
    expect(over.filter((r) => r.error === null)).toHaveLength(1);
    const { data } = await admin().from("group_orders").select("paid_halalas, balance_halalas, payment_status").eq("id", groupId).single();
    expect(data).toEqual({ paid_halalas: 10000, balance_halalas: 0, payment_status: "paid" });
  });

  it("status cannot be changed directly; completion goes through the server once", async () => {
    await cashier.client.from("group_orders").update({ status: "cancelled" }).eq("id", groupId);
    expect((await admin().from("group_orders").select("status").eq("id", groupId).single()).data?.status).toBe("pending");
    const done = await Promise.all([
      cashier.client.rpc("complete_group_order", { p_group_order_id: groupId }),
      cashier.client.rpc("complete_group_order", { p_group_order_id: groupId }),
    ]);
    expect(done.map((r) => r.error)).toEqual([null, null]);
    const { data } = await admin().from("group_orders").select("status, revenue_date").eq("id", groupId).single();
    expect(data?.status).toBe("completed");
    expect(data?.revenue_date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });
});

describe("Phase 1B cash closing, purchases and permissions", () => {
  it("closing with a difference needs a note, stores the breakdown and the owner reviews it", async () => {
    expect((await cashier.client.rpc("close_shift", { p_actual_cash_halalas: 1, p_note: "" })).error).not.toBeNull();
    expect((await cashier.client.rpc("close_shift", { p_actual_cash_halalas: 1, p_note: "counted twice" })).error).toBeNull();
    const { data: shift } = await admin()
      .from("shifts")
      .select("*")
      .eq("cashier_id", cashier.id)
      .order("opened_at", { ascending: false })
      .limit(1)
      .single();
    expect(shift.status).toBe("closed");
    const expected =
      shift.opening_cash_halalas + shift.cash_sales_halalas + shift.cash_group_payments_halalas + shift.cash_in_halalas -
      shift.cash_refunds_halalas - shift.cash_expenses_halalas - shift.cash_out_halalas;
    expect(shift.expected_cash_halalas).toBe(expected);
    expect(shift.cash_group_payments_halalas).toBe(3000);
    expect(shift.cash_difference_halalas).toBe(1 - expected);
    // closed shifts are frozen: even the owner's direct edit is refused
    expect((await owner.client.from("shifts").update({ actual_cash_halalas: expected }).eq("id", shift.id)).error).not.toBeNull();
    expect((await admin().from("shifts").select("actual_cash_halalas").eq("id", shift.id).single()).data?.actual_cash_halalas).toBe(1);
    expect((await owner.client.rpc("review_shift", { p_shift_id: shift.id, p_note: "short, discussed" })).error).toBeNull();
  });

  it("a purchase is atomic and idempotent, and direct purchase writes are refused", async () => {
    const { data: item } = await admin().from("inventory").insert({ name: `Synthetic 1B Rice ${run}`, quantity: 5, unit: "kg" }).select("id").single();
    const { data: supplier } = await admin().from("suppliers").insert({ name: `Synthetic 1B Supplier ${run}` }).select("id").single();
    const args = {
      p_supplier_id: supplier!.id,
      p_items: [{ inventory_id: item!.id, quantity: 10, unit_cost_halalas: 250 }],
      p_vat_halalas: 375,
      p_invoice_reference: `INV-${run}`,
      p_notes: "",
      p_paid_halalas: 0,
      p_payment_method: null,
      p_idempotency_key: `1b-purchase-${run}`,
    };
    const results = await Promise.all([owner.client.rpc("create_purchase", args), owner.client.rpc("create_purchase", args)]);
    expect(results.filter((r) => r.error === null).length).toBeGreaterThanOrEqual(1);
    expect((await admin().from("purchases").select("id").eq("idempotency_key", `1b-purchase-${run}`)).data).toHaveLength(1);
    expect((await admin().from("inventory").select("quantity").eq("id", item!.id).single()).data?.quantity).toBe(15);
    const { error } = await owner.client.from("purchases").insert({ purchase_number: `P-FAKE-${run}`, date_key: "2000-01-01" });
    expect(error).not.toBeNull();
  });

  it("cashiers and visitors cannot read the report or record settlements", async () => {
    expect((await cashier.client.rpc("restaurant_financial_report", { p_from: "2000-01-01", p_to: "2099-01-01" })).error).not.toBeNull();
    expect((await anonClient().rpc("restaurant_financial_report", { p_from: "2000-01-01", p_to: "2099-01-01" })).error).not.toBeNull();
    const settle = {
      p_source: "terminal", p_business_date: "2000-01-01", p_payment_method: "mada", p_terminal_id: "POS-01",
      p_reported_gross_halalas: 1, p_reported_refunds_halalas: 0, p_fees_halalas: 0, p_reported_net_halalas: 1,
      p_reference: "", p_settlement_date: null, p_notes: "", p_idempotency_key: `1b-settle-${run}`,
    };
    expect((await cashier.client.rpc("record_settlement_report", settle)).error).not.toBeNull();
    const { data: report, error } = await owner.client.rpc("restaurant_financial_report", { p_from: "2000-01-01", p_to: "2099-01-01" });
    expect(error).toBeNull();
    expect((report as { estimate_note: string }).estimate_note).toMatch(/^Preliminary operational estimate/);
  });
});
