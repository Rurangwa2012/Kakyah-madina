import { beforeAll, describe, expect, it } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { adminClient, anonClient, assertLocal, ensureUser, env, PASSWORD, signedIn, uniq } from "./helpers";

// Phase 1A acceptance tests through the real Supabase APIs (PostgREST, Auth, Storage)
// and, when KAKYAH_TEST_APP_URL is set, the app's own /api/receipts route.

let owner: { client: SupabaseClient; token: string; id: string };
let cashier: { client: SupabaseClient; token: string; id: string };
let menuId = "";
const run = uniq();

async function openShiftIfNeeded(client: SupabaseClient) {
  const { error } = await client.rpc("open_shift", { p_opening_cash_halalas: 10000, p_terminal_id: "POS-01" });
  if (error && !/already open/i.test(error.message)) throw error;
}

async function sell(client: SupabaseClient, key: string) {
  return client.rpc("finalize_sale", {
    p_items: [{ menu_id: menuId, quantity: 1 }],
    p_payments: [{ method: "cash", amount_halalas: 2000 }],
    p_discount_halalas: 0,
    p_idempotency_key: key,
    p_terminal_id: "POS-01",
    p_discount_reason: "",
  });
}

beforeAll(async () => {
  assertLocal();
  await ensureUser("owner@kakyah.test", { role: "owner", active: true, name: "Synthetic Owner" });
  await ensureUser("cashier@kakyah.test", { role: "cashier", active: true, name: "Synthetic Cashier" });
  const admin = adminClient();
  const { data: menu, error } = await admin
    .from("menu")
    .insert({ name: `Synthetic Nasi ${run}`, price_halalas: 2000, available: true })
    .select("id")
    .single();
  if (error) throw error;
  menuId = menu.id;
  owner = await signedIn("owner@kakyah.test");
  cashier = await signedIn("cashier@kakyah.test");
});

describe("Phase 1A security: anonymous visitors", () => {
  it("cannot change financial summaries", async () => {
    const { error } = await anonClient().rpc("bump_daily_summary", { p_date: "2000-01-02", p_total_sales: 999999 });
    expect(error).not.toBeNull();
    const { data } = await adminClient().from("daily_summaries").select("id").eq("id", "2000-01-02");
    expect(data ?? []).toHaveLength(0);
  });

  it("cannot read business records", async () => {
    for (const table of ["orders", "group_orders", "payments", "profiles", "expenses", "audit_logs"]) {
      const { data } = await anonClient().from(table).select("*").limit(1);
      expect(data ?? [], table).toHaveLength(0);
    }
  });

  it("cannot call business functions", async () => {
    const { error } = await anonClient().rpc("next_order_number", { p_id: "student_orders", p_prefix: "S" });
    expect(error).not.toBeNull();
  });
});

describe("Phase 1A security: self sign-up", () => {
  it("creates an inactive profile that cannot see business records", async () => {
    const email = `stranger-${run}@kakyah.test`;
    const client = anonClient();
    const { error: signUpError } = await client.auth.signUp({ email, password: PASSWORD });
    expect(signUpError).toBeNull();
    await client.auth.signInWithPassword({ email, password: PASSWORD });
    const { data: me } = await client.from("profiles").select("active, role").maybeSingle();
    expect(me?.active).toBe(false);
    const { data: groups } = await client.from("group_orders").select("*");
    expect(groups ?? []).toHaveLength(0);
    const { error: promote } = await client.from("profiles").update({ active: true, role: "owner" }).neq("id", "");
    expect(promote).not.toBeNull();
  });
});

describe("Phase 1A security: cashier limits", () => {
  it("cashier cannot promote themselves to owner", async () => {
    const { error } = await cashier.client.from("profiles").update({ role: "owner" }).eq("id", cashier.id);
    expect(error).not.toBeNull();
    const { data } = await adminClient().from("profiles").select("role").eq("id", cashier.id).single();
    expect(data?.role).toBe("cashier");
  });

  it("cashier cannot bump or edit financial summaries", async () => {
    const { error: rpcError } = await cashier.client.rpc("bump_daily_summary", { p_date: "2000-01-03", p_total_sales: 5 });
    expect(rpcError).not.toBeNull();
    const { error: updError } = await cashier.client.from("daily_summaries").update({ total_sales_halalas: 1 }).neq("id", "");
    expect(updError).not.toBeNull();
  });

  it("cashier cannot touch order counters", async () => {
    const { error } = await cashier.client.from("counters").update({ value: 0 }).eq("id", "student_orders");
    expect(error).not.toBeNull();
  });

  it("audit entries always carry the real identity", async () => {
    const marker = `forged-${run}`;
    const { error } = await cashier.client.from("audit_logs").insert({
      action: "REFUND_APPROVED",
      message: marker,
      actor_id: owner.id,
      actor_name: "Synthetic Owner",
      actor_role: "owner",
    });
    expect(error).toBeNull();
    const { data } = await adminClient().from("audit_logs").select("actor_id, actor_role, source").eq("message", marker).single();
    expect(data).toEqual({ actor_id: cashier.id, actor_role: "cashier", source: "client" });
  });

  it("cashier cannot write receipt rows or files directly", async () => {
    const { error: rowError } = await cashier.client
      .from("receipts")
      .insert({ order_number: `S-FAKE-${run}`, kind: "student", html: "<p>fake receipt</p>" });
    expect(rowError).not.toBeNull();
    const { error: fileError } = await cashier.client.storage
      .from("receipts")
      .upload(`S-FAKE-${run}-receipt.html`, new Blob(["<p>fake</p>"], { type: "text/html" }));
    expect(fileError).not.toBeNull();
  });

  it("cashier cannot create or alter group orders with client totals", async () => {
    const { error: insertError } = await cashier.client
      .from("group_orders")
      .insert({ order_number: `U-FAKE-${run}`, total_halalas: 1, payment_status: "paid", date_key: "2000-01-01" });
    expect(insertError).not.toBeNull();
  });
});

describe("Phase 1A regression: restaurant workflows still work", () => {
  let saleNumber = "";

  it("owner can sign in and is recognised", async () => {
    const { data } = await owner.client.rpc("is_owner");
    expect(data).toBe(true);
  });

  it("cashier can open a shift, sell, and the sale is idempotent", async () => {
    await openShiftIfNeeded(cashier.client);
    const key = `sale-${run}`;
    const first = await sell(cashier.client, key);
    expect(first.error).toBeNull();
    const again = await sell(cashier.client, key);
    expect(again.error).toBeNull();
    saleNumber = (first.data as { order_number: string }).order_number;
    expect((again.data as { order_number: string }).order_number).toBe(saleNumber);
    const { data: rows } = await adminClient().from("orders").select("id").eq("idempotency_key", key);
    expect(rows).toHaveLength(1);
  });

  it("cashier can create a group order priced by the server", async () => {
    const { data, error } = await cashier.client.rpc("create_group_order", {
      p_group_name: `Synthetic group ${run}`,
      p_contact_number: "0500000000",
      p_location: "Hotel",
      p_fulfillment: "pickup",
      p_pickup_time: Date.now(),
      p_items: [{ menu_id: menuId, quantity: 3 }],
      p_payment_status: "not_paid",
      p_idempotency_key: `group-${run}`,
    });
    expect(error).toBeNull();
    expect((data as { total_halalas: number }).total_halalas).toBe(6000);
    // Phase 1B: completion goes through complete_group_order (direct status updates are closed).
    const { error: statusError } = await cashier.client.rpc("complete_group_order", {
      p_group_order_id: (data as { id: string }).id,
    });
    expect(statusError).toBeNull();
  });

  it("owner can record an expense once", async () => {
    const args = {
      p_category: "utilities",
      p_description: `Synthetic electricity ${run}`,
      p_amount_halalas: 1500,
      p_payment_method: "cash",
      p_date_key: "2000-01-04",
      p_idempotency_key: `expense-${run}`,
    };
    expect((await owner.client.rpc("record_expense", args)).error).toBeNull();
    expect((await owner.client.rpc("record_expense", args)).error).toBeNull();
    const { data } = await adminClient().from("expenses").select("id").eq("idempotency_key", `expense-${run}`);
    expect(data).toHaveLength(1);
  });

  it("owner can still manage menu and employees", async () => {
    const { error: menuError } = await owner.client.from("menu").update({ price_halalas: 2000 }).eq("id", menuId);
    expect(menuError).toBeNull();
    const { error: empError } = await owner.client
      .from("profiles")
      .update({ inventory_access: true })
      .eq("id", cashier.id);
    expect(empError).toBeNull();
  });

  it("cashier can close the shift", async () => {
    const { data: shift } = await adminClient()
      .from("shifts")
      .select("id")
      .eq("cashier_id", cashier.id)
      .eq("status", "open")
      .single();
    const { data: pays } = await adminClient()
      .from("payments")
      .select("amount_halalas, orders!inner(shift_id)")
      .eq("orders.shift_id", shift!.id)
      .eq("payment_method", "cash");
    const cash = (pays ?? []).reduce((s, p) => s + (p as { amount_halalas: number }).amount_halalas, 0);
    const { error } = await cashier.client.rpc("close_shift", { p_actual_cash_halalas: 10000 + cash, p_note: "" });
    expect(error).toBeNull();
  });

  describe.skipIf(!env.appUrl)("receipts API", () => {
    const post = (token: string, body: unknown) =>
      fetch(`${env.appUrl}/api/receipts`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });

    it("stores the first receipt for a real order and never overwrites it", async () => {
      const first = await post(cashier.token, { orderNumber: saleNumber, kind: "student", html: "<p>original receipt</p>" });
      expect(first.status).toBe(200);
      const second = await post(cashier.token, { orderNumber: saleNumber, kind: "student", html: "<p>tampered receipt</p>" });
      expect(second.status).toBe(200);
      expect(await second.json()).toMatchObject({ existing: true, stored: false });
      const { data } = await adminClient().from("receipts").select("html").eq("order_number", saleNumber).single();
      expect(data?.html).toBe("<p>original receipt</p>");
    });

    it("rejects unknown orders, scripts and non-staff", async () => {
      expect((await post(cashier.token, { orderNumber: `S-NOPE-${run}`, html: "<p>receipt for nothing</p>" })).status).toBe(404);
      expect((await post(cashier.token, { orderNumber: saleNumber, html: "<script>alert(1)</script><p>x</p>" })).status).toBe(400);
      const stranger = anonClient();
      const email = `stranger2-${run}@kakyah.test`;
      await stranger.auth.signUp({ email, password: PASSWORD });
      const { data } = await stranger.auth.signInWithPassword({ email, password: PASSWORD });
      expect((await post(data.session!.access_token, { orderNumber: saleNumber, html: "<p>receipt body text</p>" })).status).toBe(403);
    });
  });
});
