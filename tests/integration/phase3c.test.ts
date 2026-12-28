import { beforeAll, describe, expect, it } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { adminClient, anonClient, assertLocal, assertNotProduction, PASSWORD, signedIn, uniq } from "./helpers";

// Phase 3C through the real Supabase APIs (LOCAL ONLY, synthetic data): the activation gate cannot be
// bypassed by a client, events wait while the ledger is off and post after activation, owner transactions
// need a second person, and the new functions refuse anonymous callers.

type Session = { client: SupabaseClient; token: string; id: string };

const run = uniq();
const admin = adminClient();
let entity = "";
let laundry = "";
let controllerA: Session;
let controllerB: Session;

async function member(label: string, grants: [string, string][]): Promise<Session> {
  const email = `${label}-${run}@kakyah.test`;
  const { data, error } = await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true, user_metadata: { name: `P3C ${label}` } });
  if (error || !data.user) throw error ?? new Error("createUser failed");
  await admin.from("profiles").update({ active: true }).eq("id", data.user.id);
  for (const [business, role] of grants) {
    const { error: grantError } = await admin.rpc("service_grant_membership", { p_user: data.user.id, p_business_code: business, p_role_code: role });
    if (grantError) throw grantError;
  }
  return signedIn(email);
}

const firstOfMonth = () => `${new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit" }).format(new Date())}-01`;
const today = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());

beforeAll(async () => {
  assertLocal();
  await assertNotProduction();
  const { data: e, error } = await admin.from("legal_entities").insert({ name: `P3C Integration Entity ${run}`, legal_name_en: `P3C Integration Entity ${run} (test)` }).select("id").single();
  if (error) throw error;
  entity = e.id;
  const { data: biz } = await admin.from("businesses").update({ legal_entity_id: entity }).eq("code", "KY-LAUNDRY").select("id").single();
  laundry = biz!.id;
  const role = `p3c_int_${run}`;
  const { data: r, error: roleError } = await admin.from("roles").insert({ code: role, name: `P3C integration controller ${run}`, scope: "business" }).select("id").single();
  if (roleError) throw roleError;
  await admin.from("role_permissions").insert(
    ["business.access", "finance.summary", "finance.reports", "finance.journal.post", "finance.adjustment.approve", "finance.period.close"].map((p) => ({
      role_id: r.id,
      permission_code: p,
    })),
  );
  controllerA = await member("controller-a", [["KY-LAUNDRY", role]]);
  controllerB = await member("controller-b", [["KY-LAUNDRY", role]]);
  const { error: settingsError } = await controllerA.client.rpc("ledger_save_entity_settings", {
    p_entity: entity,
    p_vat_status: "registered",
    p_vat_return_period: "monthly",
    p_ledger_start_date: firstOfMonth(),
  });
  if (settingsError) throw settingsError;
});

async function ownerTransaction(s: Session, key: string, amount: number) {
  return s.client.rpc("record_owner_transaction", {
    p_business: laundry,
    p_kind: "capital_contribution",
    p_owner_name: "Synthetic Owner",
    p_amount_halalas: amount,
    p_money_account: "bank",
    p_occurred_on: today(),
    p_description: "Capital (synthetic)",
    p_evidence: "Synthetic transfer",
    p_expense_category: null,
    p_vat_halalas: 0,
    p_tax_invoice_ref: "",
    p_account: null,
    p_idempotency_key: key,
  });
}

describe("Phase 3C: activation gate and owner transactions", () => {
  it("1. a finance controller cannot switch the ledger on by writing to the table", async () => {
    const { error } = await controllerA.client.from("legal_entities").update({ ledger_active: true }).eq("id", entity);
    expect(error).not.toBeNull();
    const { data } = await admin.from("legal_entities").select("ledger_active").eq("id", entity).single();
    expect(data!.ledger_active).toBe(false);
  });

  it("2. activation through the API refuses an incomplete setup and a person without group powers", async () => {
    const { error } = await controllerA.client.rpc("ledger_activate_entity", { p_entity: entity });
    expect(error?.message).toBe("Group administration permission required");
    const { error: verifyError } = await controllerA.client.rpc("ledger_verify_activation", { p_entity: entity, p_note: "looks complete" });
    expect(verifyError?.message).toMatch(/^Complete the setup first:.*commercial_registration/);
  });

  it("3. owner capital needs a second person; while the ledger is off it waits, then posts after activation", async () => {
    const { data: id, error } = await ownerTransaction(controllerA, `p3c-int-own-${run}`, 50000);
    expect(error).toBeNull();
    const { error: selfError } = await controllerA.client.rpc("decide_owner_transaction", { p_id: id, p_approve: true, p_note: "ok" });
    expect(selfError?.message).toBe("An owner transaction must be approved by someone other than the person who recorded it");
    const { error: approveError } = await controllerB.client.rpc("decide_owner_transaction", { p_id: id, p_approve: true, p_note: "bank statement checked" });
    expect(approveError).toBeNull();
    const { data: waiting } = await admin.from("posting_events").select("status, last_error").eq("source_type", "owner_transaction").eq("source_id", id).single();
    expect(waiting).toEqual({ status: "blocked", last_error: "Live posting is not activated for this legal entity" });
    // synthetic test database: switch on directly (the full verification + owner activation is pgTAP 007)
    await admin.from("legal_entities").update({ ledger_active: true }).eq("id", entity);
    const { error: retryError } = await controllerA.client.rpc("ledger_retry_events", { p_business: laundry });
    expect(retryError).toBeNull();
    const { data: posted } = await admin.from("posting_events").select("status").eq("source_type", "owner_transaction").eq("source_id", id).single();
    expect(posted!.status).toBe("posted");
  });

  it("4. the same owner transaction submitted twice in parallel is recorded once", async () => {
    const key = `p3c-int-dup-${run}`;
    const results = await Promise.all([ownerTransaction(controllerA, key, 1000), ownerTransaction(controllerA, key, 1000), ownerTransaction(controllerA, key, 1000)]);
    const ids = new Set(results.filter((r) => !r.error).map((r) => r.data));
    expect(ids.size).toBe(1);
    const { count } = await admin.from("owner_transactions").select("id", { count: "exact", head: true }).eq("idempotency_key", key);
    expect(count).toBe(1);
  });

  it("5. anonymous callers are refused by every new function", async () => {
    const anon = anonClient();
    for (const [fn, args] of [
      ["ledger_activate_entity", { p_entity: entity }],
      ["ledger_verify_activation", { p_entity: entity, p_note: "x" }],
      ["ledger_opening_preview", { p_business: laundry }],
      ["ledger_cutoff_report", { p_business: laundry, p_from: firstOfMonth(), p_to: today() }],
      ["decide_owner_transaction", { p_id: crypto.randomUUID(), p_approve: true, p_note: "x" }],
    ] as const) {
      const { error } = await anon.rpc(fn, args);
      expect(error, fn).not.toBeNull();
    }
  });
});
