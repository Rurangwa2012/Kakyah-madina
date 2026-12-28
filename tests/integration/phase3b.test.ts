import { createHash } from "node:crypto";
import { beforeAll, describe, expect, it } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { adminClient, anonClient, assertLocal, assertNotProduction, PASSWORD, signedIn, uniq } from "./helpers";

// Phase 3B general ledger through the real Supabase APIs (LOCAL ONLY, synthetic data):
// concurrency, duplicate posting, failure recovery, permissions and reconciliation.

type Session = { client: SupabaseClient; token: string; id: string };

const run = uniq();
const admin = adminClient();
let entity = "";
let restaurant = "";
let cashier: Session;
let accountant: Session;
let controllerA: Session;
let controllerB: Session;
let laundryAccountant: Session;
const MENU_ID = crypto.randomUUID();

async function member(label: string, grants: [string, string][]): Promise<Session> {
  const email = `${label}-${run}@kakyah.test`;
  const { data, error } = await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true, user_metadata: { name: `P3B ${label}` } });
  if (error || !data.user) throw error ?? new Error("createUser failed");
  await admin.from("profiles").update({ active: true }).eq("id", data.user.id);
  for (const [business, role] of grants) {
    const { error: grantError } = await admin.rpc("service_grant_membership", { p_user: data.user.id, p_business_code: business, p_role_code: role });
    if (grantError) throw grantError;
  }
  return signedIn(email);
}

async function sale(key: string, s: Session = cashier) {
  return s.client.rpc("finalize_sale", {
    p_items: [{ menu_id: MENU_ID, quantity: 1 }],
    p_payments: [{ method: "cash", amount_halalas: 2300 }],
    p_discount_halalas: 0,
    p_idempotency_key: key,
  });
}

async function entriesFor(sourceType: string, sourceIds: string[]) {
  const { data, error } = await admin.from("journal_entries").select("id, entry_number, source_id, total_halalas").eq("source_type", sourceType).in("source_id", sourceIds);
  if (error) throw error;
  return data ?? [];
}

const firstOfMonth = () => {
  const d = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit" }).format(new Date());
  return `${d}-01`;
};
const today = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());

beforeAll(async () => {
  assertLocal();
  await assertNotProduction();
  const { data: biz } = await admin.from("businesses").select("id, legal_entity_id").eq("code", "KY-RESTAURANT").single();
  restaurant = biz!.id;
  if (biz!.legal_entity_id) {
    entity = biz!.legal_entity_id;
  } else {
    const { data: e, error } = await admin.from("legal_entities").insert({ name: "Synthetic Test Entity", legal_name_en: "Synthetic Test Entity (local test)" }).select("id").single();
    if (error) throw error;
    entity = e.id;
    await admin.from("businesses").update({ legal_entity_id: entity }).eq("id", restaurant);
  }
  const role = `p3b_int_${run}`;
  const { data: r, error: roleError } = await admin.from("roles").insert({ code: role, name: `P3B integration controller ${run}`, scope: "business" }).select("id").single();
  if (roleError) throw roleError;
  await admin.from("role_permissions").insert(
    ["business.access", "finance.summary", "finance.reports", "finance.journal.post", "finance.adjustment.approve", "finance.period.close", "finance.payment.reconcile", "finance.expense.approve"].map(
      (p) => ({ role_id: r.id, permission_code: p }),
    ),
  );
  await admin.from("menu").insert({ id: MENU_ID, name: `P3B dish ${run}`, price_halalas: 2300, available: true, category: "Rice" });
  cashier = await member("cashier", [["KY-RESTAURANT", "restaurant_cashier"]]);
  accountant = await member("accountant", [["KY-RESTAURANT", "business_accountant"]]);
  controllerA = await member("controller-a", [["KY-RESTAURANT", role]]);
  controllerB = await member("controller-b", [["KY-RESTAURANT", role]]);
  laundryAccountant = await member("laundry-accountant", [["KY-LAUNDRY", "business_accountant"]]);
  const { data: ent } = await admin.from("legal_entities").select("ledger_start_date").eq("id", entity).single();
  if (!ent?.ledger_start_date) {
    const { error } = await controllerA.client.rpc("ledger_save_entity_settings", {
      p_entity: entity,
      p_vat_status: "registered",
      p_vat_return_period: "monthly",
      p_ledger_start_date: firstOfMonth(),
    });
    if (error) throw error;
  }
  // Phase 3C: live posting also needs activation (accountant verification + owner, tested in pgTAP 007).
  // The synthetic test database switches it on directly with the service role.
  await admin.from("legal_entities").update({ ledger_active: true }).eq("id", entity);
  const { error: shiftError } = await cashier.client.rpc("open_shift", { p_opening_cash_halalas: 10000, p_terminal_id: `P3B-${run}` });
  if (shiftError) throw shiftError;
});

describe("Phase 3B: posting under load", () => {
  it("1. twenty sales in parallel all succeed and each posts exactly one balanced entry", async () => {
    const keys = Array.from({ length: 20 }, (_, i) => `p3b-par-${run}-${i}`);
    const results = await Promise.all(keys.map((k) => sale(k)));
    expect(results.filter((r) => r.error).map((r) => r.error?.message)).toEqual([]);
    const ids = results.map((r) => (r.data as { id: string }).id);
    const entries = await entriesFor("order", ids);
    expect(entries).toHaveLength(20);
    expect(new Set(entries.map((e) => e.source_id)).size).toBe(20);
    expect(entries.every((e) => e.total_halalas === 2300)).toBe(true);
  });

  it("2. journal numbers stay unique and gap-free under concurrency", async () => {
    const { data } = await admin.from("journal_entries").select("entry_number").eq("legal_entity_id", entity);
    const numbers = (data ?? []).map((e) => e.entry_number as string);
    expect(new Set(numbers).size).toBe(numbers.length);
    const year = today().slice(0, 4);
    const seq = numbers.filter((n) => n.startsWith(`JE-${year}-`)).map((n) => Number(n.slice(8))).sort((a, b) => a - b);
    expect(seq[0]).toBe(1);
    expect(seq[seq.length - 1]).toBe(seq.length);
  });

  it("3. the same sale submitted five times at once creates one order and one entry", async () => {
    const key = `p3b-dup-${run}`;
    const results = await Promise.all(Array.from({ length: 5 }, () => sale(key)));
    const ids = new Set(results.filter((r) => !r.error).map((r) => (r.data as { id: string }).id));
    expect(ids.size).toBe(1);
    expect(await entriesFor("order", [...ids])).toHaveLength(1);
  });

  it("4. parallel queue retries by two controllers never post twice", async () => {
    const { count: before } = await admin.from("journal_entries").select("id", { count: "exact", head: true });
    const calls = await Promise.all([controllerA, controllerB, controllerA, controllerB].map((s) => s.client.rpc("ledger_retry_events", { p_business: restaurant })));
    expect(calls.filter((c) => c.error).map((c) => c.error?.message)).toEqual([]);
    const { data: all } = await admin.from("journal_entries").select("source_type, source_id, source_event").eq("legal_entity_id", entity).not("source_id", "is", null);
    const keys = (all ?? []).map((e) => `${e.source_type}:${e.source_id}:${e.source_event}`);
    expect(new Set(keys).size).toBe(keys.length);
    const { count: after } = await admin.from("journal_entries").select("id", { count: "exact", head: true });
    expect((after ?? 0) >= (before ?? 0)).toBe(true);
  });
});

describe("Phase 3B: accounting never stops the till", () => {
  it("5. with a posting rule broken, the sale still succeeds and waits in the queue; fixing it recovers", async () => {
    const { data: mapping } = await admin.from("account_mappings").select("id, account_id, business_id").eq("legal_entity_id", entity).eq("mapping_key", "sales.pos").is("business_id", null).single();
    await admin.from("account_mappings").delete().eq("id", mapping!.id);
    const res = await sale(`p3b-broken-${run}`);
    expect(res.error).toBeNull();
    const orderId = (res.data as { id: string }).id;
    const { data: ev } = await admin.from("posting_events").select("status, last_error").eq("source_type", "order").eq("source_id", orderId).single();
    expect(ev).toEqual({ status: "blocked", last_error: "Account mapping missing: sales.pos" });
    const { error } = await controllerA.client.rpc("ledger_set_mapping", { p_entity: entity, p_business: null, p_key: "sales.pos", p_account: mapping!.account_id });
    expect(error).toBeNull();
    await controllerB.client.rpc("ledger_retry_events", { p_business: restaurant });
    expect(await entriesFor("order", [orderId])).toHaveLength(1);
  });
});

describe("Phase 3B: permissions through the API", () => {
  it("6. a cashier reads no ledger and runs no report", async () => {
    const { data } = await cashier.client.from("journal_entries").select("id");
    expect(data).toEqual([]);
    const { error } = await cashier.client.rpc("ledger_trial_balance", { p_entity: entity, p_from: firstOfMonth(), p_to: today() });
    expect(error?.message).toBe("Financial report access required");
    const { error: insertError } = await cashier.client.from("journal_lines").insert({ entry_id: crypto.randomUUID(), line_no: 1 });
    expect(insertError?.message).toMatch(/permission denied/);
  });

  it("7. a laundry accountant sees nothing of the restaurant's ledger", async () => {
    const { data } = await laundryAccountant.client.rpc("ledger_my_entities");
    expect((data as { entities: Array<{ id: string }> }).entities.map((e) => e.id)).not.toContain(entity);
    const { data: lines } = await laundryAccountant.client.from("journal_lines").select("id");
    expect(lines).toEqual([]);
  });

  it("8. anonymous callers are refused", async () => {
    const { error } = await anonClient().rpc("ledger_dashboard", { p_entity: entity });
    expect(error?.message).toMatch(/permission denied/);
  });

  it("9. an accountant can prepare but not approve; nobody approves their own journal", async () => {
    const { data: accounts } = await accountant.client.from("ledger_accounts").select("id, code").eq("legal_entity_id", entity).in("code", ["6990", "1120"]);
    const byCode = Object.fromEntries((accounts ?? []).map((a) => [a.code, a.id]));
    const lines = [{ account_id: byCode["6990"], debit: 100 }, { account_id: byCode["1120"], credit: 100 }];
    const { data: draft, error } = await accountant.client.rpc("ledger_prepare_journal", {
      p_business: restaurant, p_kind: "manual", p_entry_date: today(), p_description: "P3B integration journal", p_lines: lines, p_idempotency_key: `p3b-j-${run}`,
    });
    expect(error).toBeNull();
    const { error: own } = await accountant.client.rpc("ledger_approve_journal", { p_draft: draft });
    expect(own?.message).toBe("Adjustment approval permission required");
    const { data: draft2 } = await controllerA.client.rpc("ledger_prepare_journal", {
      p_business: restaurant, p_kind: "manual", p_entry_date: today(), p_description: "P3B controller journal", p_lines: lines, p_idempotency_key: `p3b-j2-${run}`,
    });
    const { error: self } = await controllerA.client.rpc("ledger_approve_journal", { p_draft: draft2 });
    expect(self?.message).toBe("A journal must be approved by someone other than the person who prepared it");
    const { error: ok } = await controllerB.client.rpc("ledger_approve_journal", { p_draft: draft });
    expect(ok).toBeNull();
  });

  it("10. an accountant cannot raise their own access", async () => {
    const { error } = await accountant.client.rpc("assign_membership", { p_user: accountant.id, p_business: restaurant, p_role_code: "restaurant_owner", p_branch: null });
    expect(error).not.toBeNull();
  });
});

describe("Phase 3B: reports and reconciliation through the API", () => {
  it("11. the trial balance balances and the balance sheet balances", async () => {
    const { data: tb, error } = await accountant.client.rpc("ledger_trial_balance", { p_entity: entity, p_from: firstOfMonth(), p_to: today() });
    expect(error).toBeNull();
    expect((tb as { total_debit: number }).total_debit).toBe((tb as { total_credit: number }).total_credit);
    const { data: bs } = await accountant.client.rpc("ledger_balance_sheet", { p_entity: entity, p_as_of: today() });
    expect((bs as { balanced: boolean }).balanced).toBe(true);
  });

  it("12. a Hala/mada settlement is compared with the system and never becomes revenue", async () => {
    const owner = await member("rec-owner", [["KY-RESTAURANT", "restaurant_owner"]]);
    const { data: pnlBefore } = await accountant.client.rpc("ledger_profit_and_loss", { p_entity: entity, p_from: firstOfMonth(), p_to: today() });
    const { error } = await owner.client.rpc("record_settlement_report", {
      p_source: "terminal", p_business_date: today(), p_payment_method: "mada", p_terminal_id: `T-${run}`, p_reported_gross_halalas: 1000, p_reported_refunds_halalas: 0,
      p_fees_halalas: 8, p_reported_net_halalas: 992, p_reference: `HALA-${run}`, p_settlement_date: today(), p_notes: "", p_idempotency_key: `p3b-set-${run}`,
    });
    expect(error).toBeNull();
    const { data: pnlAfter } = await accountant.client.rpc("ledger_profit_and_loss", { p_entity: entity, p_from: firstOfMonth(), p_to: today() });
    type Pnl = { summary: { revenue: number; operating_expenses: number } };
    expect((pnlAfter as Pnl).summary.revenue).toBe((pnlBefore as Pnl).summary.revenue);
    expect((pnlAfter as Pnl).summary.operating_expenses - (pnlBefore as Pnl).summary.operating_expenses).toBe(8);
    const { data: clearing } = await controllerA.client.rpc("ledger_clearing_report", { p_business: restaurant, p_from: today(), p_to: today() });
    expect((clearing as { days: Array<{ method: string }> }).days.some((d) => d.method === "mada")).toBe(true);
  });

  it("13. the same bank statement file cannot be imported twice", async () => {
    const { data: bank } = await admin.from("ledger_accounts").select("id").eq("legal_entity_id", entity).eq("code", "1150").single();
    const lines = [{ date: today(), description: "Synthetic settlement", amount_halalas: 992, reference: `HALA-${run}` }];
    const args = { p_account: bank!.id, p_source: "bank", p_file_name: `stmt-${run}.csv`, p_sha256: createHash("sha256").update(`stmt-${run}`).digest("hex"), p_lines: lines };
    const first = await controllerA.client.rpc("finance_import_statement", args);
    expect(first.error).toBeNull();
    const second = await controllerA.client.rpc("finance_import_statement", args);
    expect(second.error).not.toBeNull();
    const { data: suggestions } = await controllerA.client.rpc("finance_statement_suggestions", { p_import: first.data });
    const row = (suggestions as Array<{ statement_line_id: string; candidates: Array<{ journal_line_id: string }> }>)[0];
    expect(row.candidates.length).toBeGreaterThan(0);
    const { error } = await controllerA.client.rpc("finance_match_statement_line", { p_line: row.statement_line_id, p_journal_line: row.candidates[0].journal_line_id });
    expect(error).toBeNull();
  });

  it("14. exporting a report is written to the activity log", async () => {
    const { error } = await accountant.client.rpc("ledger_log_export", { p_report: "trial_balance", p_entity: entity, p_business: null, p_params: { run } });
    expect(error).toBeNull();
    const { data } = await admin.from("audit_logs").select("action, meta").eq("action", "FINANCE_EXPORT").order("created_at", { ascending: false }).limit(5);
    expect((data ?? []).some((r) => (r.meta as { params?: { run?: string } })?.params?.run === run)).toBe(true);
  });
});
