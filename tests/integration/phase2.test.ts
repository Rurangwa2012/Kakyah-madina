import { beforeAll, describe, expect, it } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { adminClient, anonClient, assertLocal, ensureUser, env, PASSWORD, signedIn, uniq } from "./helpers";

// Phase 2 acceptance tests through the real Supabase APIs and the app's server routes:
// one login, business memberships, isolation between businesses, delegated administration.

type Session = { client: SupabaseClient; token: string; id: string };
type Access = {
  group_permissions: string[];
  businesses: { id: string; code: string; permissions: string[] }[];
};

const run = uniq();
const ids: Record<string, string> = {};
let groupOwner: Session;
let owner: Session;
let cashier: Session;
let laundry: Session;
let catering: Session;
let dual: Session;
let investor: Session;

async function member(label: string, grants: [string | null, string][]): Promise<Session> {
  const email = `${label}-${run}@kakyah.test`;
  const admin = adminClient();
  const { data, error } = await admin.auth.admin.createUser({
    email,
    password: PASSWORD,
    email_confirm: true,
    user_metadata: { name: `Synthetic ${label}` },
  });
  if (error || !data.user) throw error ?? new Error("createUser failed");
  await admin.from("profiles").update({ active: true }).eq("id", data.user.id);
  for (const [business, role] of grants) {
    const { error: grantError } = await admin.rpc("service_grant_membership", {
      p_user: data.user.id,
      p_business_code: business,
      p_role_code: role,
    });
    if (grantError) throw grantError;
  }
  return signedIn(email);
}

async function access(session: Session): Promise<Access> {
  const { data, error } = await session.client.rpc("my_access");
  if (error) throw error;
  return data as Access;
}

const codes = (a: Access) => a.businesses.map((b) => b.code).sort();
const today = new Date().toISOString().slice(0, 10);

beforeAll(async () => {
  assertLocal();
  const admin = adminClient();
  const { data: businesses } = await admin.from("businesses").select("id, code");
  for (const b of businesses ?? []) ids[b.code] = b.id;

  await ensureUser("owner@kakyah.test", { role: "owner", active: true, name: "Synthetic Owner" });
  await ensureUser("cashier@kakyah.test", { role: "cashier", active: true, name: "Synthetic Cashier" });
  owner = await signedIn("owner@kakyah.test");
  cashier = await signedIn("cashier@kakyah.test");

  groupOwner = await member("group-owner", []);
  const { error } = await admin.rpc("bootstrap_group_owner", {
    // Each run adds a synthetic owner to the local database; adding another is deliberate here.
    p_email: `group-owner-${run}@kakyah.test`,
    p_allow_additional: true,
  });
  if (error) throw error;
  laundry = await member("laundry", [["KY-LAUNDRY", "laundry_manager"]]);
  catering = await member("catering", [["KY-CATERING", "catering_employee"]]);
  dual = await member("dual", [
    ["KY-RESTAURANT", "restaurant_cashier"],
    ["KY-LAUNDRY", "laundry_receptionist"],
  ]);
  investor = await member("investor", [["KY-RESTAURANT", "investor"]]); // Phase 3A: per business
});

describe("Phase 2: one login, workspaces from memberships", () => {
  it("1. owner signs in with restaurant owner powers only (no automatic group ownership)", async () => {
    const a = await access(owner);
    expect(codes(a)).toEqual(["KY-RESTAURANT"]);
    expect(a.businesses[0].permissions).toContain("restaurant.admin");
    expect(a.group_permissions).toEqual([]);
  });

  it("2. cashier signs in with restaurant selling only", async () => {
    const a = await access(cashier);
    expect(codes(a)).toEqual(["KY-RESTAURANT"]);
    // Phase 3A split refunds and shift closing out of selling; the cashier keeps exactly those powers.
    expect(a.businesses[0].permissions.sort()).toEqual([
      "business.access",
      "restaurant.refund.payout",
      "restaurant.refund.request",
      "restaurant.sell",
      "restaurant.shift.close",
    ]);
  });

  it("3. one session works in two businesses without signing in again", async () => {
    expect(codes(await access(dual))).toEqual(["KY-LAUNDRY", "KY-RESTAURANT"]);
    const { data: visible } = await dual.client.from("businesses").select("code");
    expect((visible ?? []).map((b) => b.code).sort()).toEqual(["KY-LAUNDRY", "KY-RESTAURANT"]);
    const { error } = await dual.client.from("orders").select("id").limit(1);
    expect(error).toBeNull();
  });

  it("the deliberately granted group owner sees every business and group permissions", async () => {
    const a = await access(groupOwner);
    expect(codes(a)).toEqual(expect.arrayContaining(["KY-CATERING", "KY-LAUNDRY", "KY-RESTAURANT"]));
    expect(a.group_permissions).toContain("group.users");
  });
});

describe("Phase 2: isolation between businesses", () => {
  it("4. restaurant-only user cannot see or report on laundry", async () => {
    const { data } = await cashier.client.from("businesses").select("code");
    expect((data ?? []).map((b) => b.code)).toEqual(["KY-RESTAURANT"]);
    const { error } = await owner.client.rpc("finance_business_report", { p_business: ids["KY-LAUNDRY"], p_from: today, p_to: today });
    expect(error?.message).toMatch(/financial access required/i);
  });

  it("5. laundry-only user cannot read or write restaurant data", async () => {
    for (const table of ["orders", "payments", "menu", "shifts", "expenses", "inventory", "group_orders"]) {
      const { data } = await laundry.client.from(table).select("id").limit(1);
      expect(data ?? [], table).toHaveLength(0);
    }
    const { error: shiftError } = await laundry.client.rpc("open_shift", { p_opening_cash_halalas: 0, p_terminal_id: "POS-01" });
    expect(shiftError).not.toBeNull();
    const { error: saleError } = await laundry.client.rpc("finalize_sale", {
      p_items: [],
      p_payments: [],
      p_discount_halalas: 0,
      p_idempotency_key: `laundry-${run}`,
      p_terminal_id: "POS-01",
      p_discount_reason: "",
    });
    expect(saleError).not.toBeNull();
    const { data: biz } = await laundry.client.from("businesses").select("code");
    expect((biz ?? []).map((b) => b.code)).toEqual(["KY-LAUNDRY"]);
  });

  it("6. catering-only user sees only catering", async () => {
    expect(codes(await access(catering))).toEqual(["KY-CATERING"]);
    const { data } = await catering.client.from("businesses").select("code");
    expect((data ?? []).map((b) => b.code)).toEqual(["KY-CATERING"]);
    const { data: orders } = await catering.client.from("orders").select("id").limit(1);
    expect(orders ?? []).toHaveLength(0);
  });

  it("7. finance needs explicit financial permissions", async () => {
    const restaurant = ids["KY-RESTAURANT"];
    for (const session of [cashier, laundry, catering]) {
      const summary = await session.client.rpc("finance_summary", { p_business: restaurant, p_from: today, p_to: today });
      expect(summary.error).not.toBeNull();
      const consolidated = await session.client.rpc("finance_consolidated", { p_from: today, p_to: today });
      expect(consolidated.error).not.toBeNull();
    }
    const allowed = await investor.client.rpc("finance_summary", { p_business: restaurant, p_from: today, p_to: today });
    expect(allowed.error).toBeNull();
    const full = await investor.client.rpc("finance_business_report", { p_business: restaurant, p_from: today, p_to: today });
    expect(full.error).not.toBeNull();
    const group = await groupOwner.client.rpc("finance_consolidated", { p_from: today, p_to: today });
    expect(group.error).toBeNull();
    expect(JSON.stringify(group.data)).toMatch(/estimate/i);
  });

  it("14. a record cannot point at another business's parent", async () => {
    const admin = adminClient();
    const { data: menu, error: menuError } = await admin
      .from("menu")
      .insert({ name: `Synthetic cross ${run}`, price_halalas: 1000, available: false })
      .select("id, business_id")
      .single();
    expect(menuError).toBeNull();
    expect(menu?.business_id).toBe(ids["KY-RESTAURANT"]);
    const { error } = await admin
      .from("recipes")
      .insert({ menu_id: menu!.id, business_id: ids["KY-LAUNDRY"], name: "cross-business" });
    expect(error).not.toBeNull();
    const { data: none } = await admin.from("recipes").select("id").eq("menu_id", menu!.id);
    expect(none ?? []).toHaveLength(0);
  });
});

describe("Phase 2: administration and revocation", () => {
  it("8. cashier cannot give themselves or others permissions", async () => {
    const self = await cashier.client.rpc("assign_membership", {
      p_user: cashier.id,
      p_business: ids["KY-RESTAURANT"],
      p_role_code: "restaurant_owner",
      p_branch: null,
    });
    expect(self.error).not.toBeNull();
    const direct = await cashier.client.from("business_memberships").insert({
      user_id: cashier.id,
      business_id: ids["KY-RESTAURANT"],
    });
    expect(direct.error).not.toBeNull();
    const { error } = await cashier.client.from("profiles").update({ role: "owner" }).eq("id", cashier.id);
    expect(error).not.toBeNull();
    expect((await access(cashier)).businesses[0].permissions).not.toContain("restaurant.admin");
  });

  it("restaurant owner cannot grant laundry roles; group owner can", async () => {
    const target = await member("target", []);
    const denied = await owner.client.rpc("assign_membership", {
      p_user: target.id,
      p_business: ids["KY-LAUNDRY"],
      p_role_code: "laundry_worker",
      p_branch: null,
    });
    expect(denied.error).not.toBeNull();
    const granted = await groupOwner.client.rpc("assign_membership", {
      p_user: target.id,
      p_business: ids["KY-LAUNDRY"],
      p_role_code: "laundry_worker",
      p_branch: null,
    });
    expect(granted.error).toBeNull();
    expect(codes(await access(target))).toEqual(["KY-LAUNDRY"]);
  });

  it("9. a deactivated employee is blocked on the next request", async () => {
    const worker = await member("disable-me", [["KY-RESTAURANT", "restaurant_cashier"]]);
    expect((await worker.client.from("businesses").select("code")).data).toHaveLength(1);
    const { error } = await owner.client.rpc("set_employee_active", { p_user: worker.id, p_active: false });
    expect(error).toBeNull();
    expect((await worker.client.from("businesses").select("code")).data ?? []).toHaveLength(0);
    expect((await worker.client.from("menu").select("id").limit(1)).data ?? []).toHaveLength(0);
    const shift = await worker.client.rpc("open_shift", { p_opening_cash_halalas: 0, p_terminal_id: "POS-01" });
    expect(shift.error).not.toBeNull();
  });

  it("10. a revoked membership blocks the same session's next request", async () => {
    const worker = await member("revoke-me", [["KY-RESTAURANT", "restaurant_cashier"]]);
    expect((await worker.client.from("menu").select("id").limit(1)).error).toBeNull();
    const { data: rows } = await owner.client
      .from("business_memberships")
      .select("id")
      .eq("user_id", worker.id)
      .eq("active", true);
    expect(rows).toHaveLength(1);
    const { error } = await owner.client.rpc("revoke_membership", { p_membership: rows![0].id, p_reason: "test" });
    expect(error).toBeNull();
    expect(codes(await access(worker))).toEqual([]);
    const shift = await worker.client.rpc("open_shift", { p_opening_cash_halalas: 0, p_terminal_id: "POS-01" });
    expect(shift.error).not.toBeNull();
  });

  it("22. a new business uses the same login infrastructure", async () => {
    const code = `KY-TEST-${run.toUpperCase().slice(0, 6)}`;
    const { data: id, error } = await groupOwner.client.rpc("admin_save_business", {
      p_id: null,
      p_code: code,
      p_name: "Synthetic test business",
      p_description: "",
      p_business_type: "laundry",
      p_legal_entity_id: null,
      p_contact_phone: "",
      p_contact_email: "",
      p_address: "",
      p_operating_hours: {},
      p_active: true,
    });
    expect(error).toBeNull();
    const worker = await member("new-biz", []);
    const grant = await groupOwner.client.rpc("assign_membership", {
      p_user: worker.id,
      p_business: id,
      p_role_code: "laundry_receptionist",
      p_branch: null,
    });
    expect(grant.error).toBeNull();
    expect(codes(await access(worker))).toEqual([code]);
  });
});

describe.skipIf(!env.appUrl)("Phase 2: server routes", () => {
  const post = (path: string, token: string | null, body: unknown) =>
    fetch(`${env.appUrl}${path}`, {
      method: "POST",
      headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
  const newEmployee = (businessId: string | null, roleCode: string) => ({
    name: "Synthetic Route Employee",
    email: `route-${uniq()}@kakyah.test`,
    password: PASSWORD,
    businessId,
    roleCode,
  });

  it("11. /api/employees rejects strangers, cashiers and other businesses", async () => {
    expect((await post("/api/employees", null, newEmployee(ids["KY-RESTAURANT"], "restaurant_cashier"))).status).toBe(401);
    expect((await post("/api/employees", cashier.token, newEmployee(ids["KY-RESTAURANT"], "restaurant_cashier"))).status).toBe(403);
    expect((await post("/api/employees", laundry.token, newEmployee(ids["KY-RESTAURANT"], "restaurant_cashier"))).status).toBe(403);
    expect((await post("/api/employees", owner.token, newEmployee(null, "group_owner"))).status).toBe(403);
  });

  it("/api/employees creates a login with exactly the granted access", async () => {
    const body = newEmployee(ids["KY-LAUNDRY"], "laundry_receptionist");
    const res = await post("/api/employees", groupOwner.token, body);
    expect(res.status).toBe(200);
    const created = await signedIn(body.email);
    expect(codes(await access(created))).toEqual(["KY-LAUNDRY"]);
    expect((await created.client.from("orders").select("id").limit(1)).data ?? []).toHaveLength(0);
  });

  it("13. /api/receipts rejects users of other businesses", async () => {
    const res = await post("/api/receipts", laundry.token, { orderNumber: "S-0001", html: "<p>receipt body text</p>" });
    expect(res.status).toBe(403);
    expect((await post("/api/receipts", null, { orderNumber: "S-0001", html: "<p>x</p>" })).status).toBe(401);
  });

  it("server routes are rate limited per user", async () => {
    const statuses: number[] = [];
    for (let i = 0; i < 10; i += 1) {
      statuses.push((await post("/api/employees", catering.token, newEmployee(ids["KY-CATERING"], "catering_employee"))).status);
    }
    expect(statuses).toContain(429);
  });
});
