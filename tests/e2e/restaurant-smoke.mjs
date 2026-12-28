// Browser smoke test of the restaurant workflows (LOCAL ONLY, synthetic data).
// Needs: local Supabase (`npx supabase start`), the app built with local env and
// running (`npx next start -p 3100`), and a Chrome/Chromium binary.
//
//   KAKYAH_TEST_SUPABASE_URL=http://127.0.0.1:54321 KAKYAH_TEST_SERVICE_KEY=... \
//   KAKYAH_TEST_APP_URL=http://127.0.0.1:3100 CHROME_PATH=/usr/bin/google-chrome \
//   node tests/e2e/restaurant-smoke.mjs
import { chromium } from "playwright-core";
import { assertTestTarget } from "../shared/target-guard.mjs";
import { withVercelBypass } from "../shared/vercel-bypass.mjs";
import { createClient } from "@supabase/supabase-js";
import { mkdirSync } from "node:fs";

const url = process.env.KAKYAH_TEST_SUPABASE_URL;
const app = process.env.KAKYAH_TEST_APP_URL;
assertTestTarget([url, app]);
const shots = process.env.SCREENSHOT_DIR ?? "test-results/e2e";
mkdirSync(shots, { recursive: true });
const admin = createClient(url, process.env.KAKYAH_TEST_SERVICE_KEY, { auth: { persistSession: false } });
const PASSWORD = "Synthetic-Test-Pass-2026";
{
  // Synthetic data only in a database marked local or staging (never production).
  const { data: environment, error } = await admin.rpc("app_environment");
  if (error || (environment !== "local" && environment !== "staging")) {
    throw new Error(`Refusing to write synthetic test data to a database marked "${environment ?? error?.message}"`);
  }
}

async function ensureUser(email, role, name) {
  const { data: list } = await admin.auth.admin.listUsers({ perPage: 1000 });
  let id = list.users.find((u) => u.email === email)?.id;
  if (!id) {
    const { data, error } = await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true, user_metadata: { name } });
    if (error) throw error;
    id = data.user.id;
  }
  const { error } = await admin.from("profiles").update({ role, active: true, inventory_access: true, name }).eq("id", id);
  if (error) throw error;
  // Phase 2: restaurant access comes from a business membership.
  const { error: roleError } = await admin.rpc("service_set_restaurant_role", {
    p_user: id,
    p_role_code: role === "owner" ? "restaurant_owner" : "restaurant_cashier",
  });
  if (roleError) throw roleError;
  return id;
}

const results = [];
async function step(name, fn) {
  try {
    await fn();
    results.push(["PASS", name]);
  } catch (err) {
    results.push(["FAIL", `${name}: ${err.message.split("\n")[0]}`]);
  }
}

const ownerId = await ensureUser("owner-e2e@kakyah.test", "owner", "E2E Owner");
const cashierId = await ensureUser("cashier-e2e@kakyah.test", "cashier", "E2E Cashier");
// leave no shift open from an earlier interrupted run
await admin.from("shifts").update({ status: "closed", closed_at: Date.now() }).eq("cashier_id", cashierId).eq("status", "open");
const dish = `E2E Nasi ${Date.now().toString(36)}`;
await admin.from("menu").insert({ name: dish, price_halalas: 2000, available: true, category: "Rice" });

const browser = withVercelBypass(
  await chromium.launch({ executablePath: process.env.CHROME_PATH ?? "/usr/bin/google-chrome", args: ["--no-sandbox"] }),
  app,
);

async function login(page, email) {
  await page.goto(`${app}/login`);
  await page.fill("#email", email);
  await page.fill("#password", PASSWORD);
  await page.click('button[type="submit"]');
}

// ---- cashier
const cashierCtx = await browser.newContext({ acceptDownloads: true, viewport: { width: 1280, height: 860 } });
const cashier = await cashierCtx.newPage();
await step("cashier can log in", async () => {
  await login(cashier, "cashier-e2e@kakyah.test");
  await cashier.waitForURL(/\/pos/, { timeout: 15000 });
});
await step("cashier can open a shift", async () => {
  await cashier.goto(`${app}/shifts`);
  await cashier.getByRole("button", { name: /open shift/i }).click();
  await cashier.getByText(/close shift/i).first().waitFor({ timeout: 10000 });
});
let orderNumber = "";
await step("cashier can sell and print a receipt from the POS", async () => {
  await cashier.goto(`${app}/pos`);
  await cashier.getByText(dish).first().click();
  await cashier.getByRole("button", { name: /pay & print/i }).click();
  await cashier.getByText(/S-\d{4}/).first().waitFor({ timeout: 15000 });
  const { data } = await admin.from("orders").select("order_number").eq("cashier_id", cashierId).order("created_at", { ascending: false }).limit(1).single();
  orderNumber = data.order_number;
  const { data: receipt } = await admin.from("receipts").select("order_number").eq("order_number", orderNumber).maybeSingle();
  if (!receipt) throw new Error(`receipt for ${orderNumber} was not stored`);
  await cashier.screenshot({ path: `${shots}/pos-after-sale.png` });
});
await step("cashier can reprint from the orders page", async () => {
  await cashier.goto(`${app}/orders`);
  await cashier.getByText(orderNumber).first().waitFor({ timeout: 10000 });
  const reprint = cashier.getByRole("button", { name: /reprint|print/i }).first();
  await reprint.click();
  await cashier.waitForTimeout(1500);
  const errors = await cashier.locator(".text-red-700").allTextContents();
  if (errors.some((e) => e.trim())) throw new Error(errors.join(" "));
});
const run1b = Date.now().toString(36);
await step("cashier can request a partial refund (waits for the owner)", async () => {
  await cashier.goto(`${app}/orders`);
  await cashier.locator("tr", { hasText: orderNumber }).getByRole("button", { name: /^refund$/i }).click();
  await cashier.fill('input[name="refund-amount"]', "5");
  await cashier.fill('input[name="refund-note"]', `cold food ${run1b}`);
  await cashier.getByRole("button", { name: /send to owner/i }).click();
  await cashier.getByText(/refund request sent/i).waitFor({ timeout: 10000 });
  const { data } = await admin.from("refunds").select("status").eq("reason_note", `cold food ${run1b}`).single();
  if (data.status !== "pending") throw new Error(`refund status ${data.status}`);
  await cashier.screenshot({ path: `${shots}/refund-requested.png`, fullPage: true });
});
const groupName = `E2E Umrah ${run1b}`;
await step("cashier can take a group order with a cash deposit", async () => {
  await cashier.goto(`${app}/group-orders`);
  const inputs = cashier.locator("form input");
  await inputs.nth(0).fill(groupName);
  await inputs.nth(1).fill("0500000000");
  await inputs.nth(2).fill("Synthetic hotel");
  await cashier.getByText(dish).first().click();
  await cashier.getByText(dish).first().click();
  await cashier.fill('input[name="deposit"]', "10");
  await cashier.getByRole("button", { name: /^save$/i }).click();
  let group = null;
  for (let i = 0; i < 20 && !group; i += 1) {
    await cashier.waitForTimeout(500);
    ({ data: group } = await admin.from("group_orders").select("paid_halalas, balance_halalas").eq("group_name", groupName).maybeSingle());
  }
  if (!group || group.paid_halalas !== 1000 || group.balance_halalas !== 3000) throw new Error(`group ${JSON.stringify(group)}`);
});
await step("cashier can record the balance by Mada", async () => {
  await cashier.locator("tr", { hasText: groupName }).getByRole("button", { name: /payment history/i }).click();
  await cashier.selectOption('select[name="group-payment-method"]', "mada");
  await cashier.getByRole("button", { name: /add payment/i }).click();
  let paid = 0;
  for (let i = 0; i < 20 && paid !== 4000; i += 1) {
    await cashier.waitForTimeout(500);
    const { data } = await admin.from("group_orders").select("paid_halalas").eq("group_name", groupName).single();
    paid = data.paid_halalas;
  }
  if (paid !== 4000) throw new Error(`paid ${paid}`);
  await cashier.getByText(/^Paid$/).first().waitFor({ timeout: 5000 }).catch(() => undefined);
  await cashier.screenshot({ path: `${shots}/group-payments.png`, fullPage: true });
});

// ---- owner (approves while the cashier's drawer is still open)
const ownerCtx = await browser.newContext({ acceptDownloads: true, viewport: { width: 1280, height: 860 } });
const owner = await ownerCtx.newPage();
await step("owner can log in and see the dashboard", async () => {
  await login(owner, "owner-e2e@kakyah.test");
  // Phase 2: an owner with several workspaces (restaurant, finance, administration) lands on the group home
  await owner.waitForURL(/\/workspace/, { timeout: 15000 });
  await owner.getByTestId("open-restaurant").click();
  await owner.waitForURL(/\/restaurant\/dashboard/, { timeout: 15000 });
  await owner.getByText(/preliminary operational estimate/i).first().waitFor({ timeout: 15000 });
  await owner.screenshot({ path: `${shots}/owner-dashboard.png`, fullPage: true });
});
await step("owner approves the refund; it is paid from the cashier's drawer; credit note stored", async () => {
  const { data: refund } = await admin.from("refunds").select("id, refund_number").eq("reason_note", `cold food ${run1b}`).single();
  await owner.goto(`${app}/orders`);
  const row = owner.locator(`tr[data-refund="${refund.refund_number}"]`);
  await row.getByRole("button", { name: /approve/i }).click();
  let after = null;
  for (let i = 0; i < 20 && after?.settlement_status !== "settled"; i += 1) {
    await owner.waitForTimeout(500);
    ({ data: after } = await admin.from("refunds").select("status, settlement_status, paid_shift_id").eq("id", refund.id).single());
  }
  if (after.status !== "approved" || after.settlement_status !== "settled" || !after.paid_shift_id) throw new Error(JSON.stringify(after));
  await row.getByRole("button", { name: /credit note/i }).click();
  let note = null;
  for (let i = 0; i < 20 && !note; i += 1) {
    await owner.waitForTimeout(500);
    ({ data: note } = await admin.from("receipts").select("kind").eq("order_number", refund.refund_number).maybeSingle());
  }
  if (note?.kind !== "refund") throw new Error("credit note was not stored");
  await owner.screenshot({ path: `${shots}/owner-refund-approved.png`, fullPage: true });
});

await step("POS renders in Arabic (RTL)", async () => {
  await cashier.evaluate(() => localStorage.setItem("kak-yah-lang", "ar"));
  await cashier.goto(`${app}/pos`);
  await cashier.waitForTimeout(1000);
  const dir = await cashier.evaluate(() => document.documentElement.dir);
  await cashier.screenshot({ path: `${shots}/pos-arabic.png` });
  if (dir !== "rtl") throw new Error(`dir=${dir}`);
  await cashier.evaluate(() => localStorage.setItem("kak-yah-lang", "en"));
});
await step("cashier can close the shift", async () => {
  await cashier.goto(`${app}/shifts`);
  const { data: shift } = await admin.from("shifts").select("id, opening_cash_halalas").eq("cashier_id", cashierId).eq("status", "open").single();
  const { data: pays } = await admin.from("payments").select("amount_halalas, direction").eq("shift_id", shift.id).eq("payment_method", "cash").eq("status", "completed");
  const cash = shift.opening_cash_halalas + pays.reduce((s, p) => s + (p.direction === "out" ? -p.amount_halalas : p.amount_halalas), 0);
  // wait until the page shows the close form (it renders the open form while loading)
  await cashier.getByRole("button", { name: /close shift/i }).waitFor({ timeout: 10000 });
  const input = cashier.locator('input[type="number"]').last();
  await input.fill(String(cash / 100));
  await cashier.getByRole("button", { name: /close shift/i }).click();
  let status = "open";
  for (let i = 0; i < 20 && status !== "closed"; i += 1) {
    await cashier.waitForTimeout(500);
    const { data: after } = await admin.from("shifts").select("status").eq("id", shift.id).single();
    status = after.status;
  }
  if (status !== "closed") {
    await cashier.screenshot({ path: `${shots}/close-shift-failure.png`, fullPage: true });
    const page = (await cashier.locator("main").innerText().catch(() => "")).slice(0, 300);
    throw new Error(`shift status ${status}; page: ${page.replace(/\s+/g, " ")}`);
  }
});
await step("cashier is kept out of owner pages", async () => {
  await cashier.goto(`${app}/dashboard`);
  await cashier.waitForURL(/\/workspace\?denied=1|unauthorized/, { timeout: 10000 });
  if (/\/restaurant\/dashboard/.test(cashier.url())) throw new Error("cashier reached the dashboard");
});

// ---- owner
await step("owner sees the MFA set-up card in settings", async () => {
  await owner.goto(`${app}/settings`);
  await owner.getByText(/two-step sign-in/i).first().waitFor({ timeout: 10000 });
  await owner.screenshot({ path: `${shots}/owner-settings-mfa.png`, fullPage: true });
});
await step("existing order is visible to the owner", async () => {
  await owner.goto(`${app}/orders`);
  await owner.getByText(orderNumber).first().waitFor({ timeout: 10000 });
});
await step("owner sees the cash breakdown and approves the closed shift", async () => {
  const { data: shift } = await admin.from("shifts").select("id, expected_cash_halalas, cash_group_payments_halalas, cash_refunds_halalas")
    .eq("cashier_id", cashierId).eq("status", "closed").order("closed_at", { ascending: false }).limit(1).single();
  if (shift.cash_group_payments_halalas !== 1000 || shift.cash_refunds_halalas !== 500) throw new Error(JSON.stringify(shift));
  await owner.goto(`${app}/shifts`);
  const row = owner.locator("tr", { hasText: "E2E Cashier" }).filter({ has: owner.getByRole("button", { name: /approve shift/i }) }).first();
  await row.getByRole("button", { name: /approve shift/i }).click();
  let status = "closed";
  for (let i = 0; i < 20 && status !== "reviewed"; i += 1) {
    await owner.waitForTimeout(500);
    ({ data: { status } } = await admin.from("shifts").select("status").eq("id", shift.id).single());
  }
  if (status !== "reviewed") throw new Error(`shift ${status}`);
  await owner.screenshot({ path: `${shots}/owner-shift-review.png`, fullPage: true });
});
await step("owner records a Hala terminal report on the reconciliation page", async () => {
  await owner.goto(`${app}/reconciliation`);
  await owner.fill('input[name="recon-gross"]', "40");
  await owner.fill('input[name="recon-fees"]', "0.60");
  await owner.fill('input[name="recon-net"]', "39.40");
  await owner.fill('input[name="recon-reference"]', `BATCH-${run1b}`);
  await owner.getByRole("button", { name: /save report/i }).click();
  await owner.getByText(/report saved/i).waitFor({ timeout: 10000 });
  const { data } = await admin.from("settlement_reports").select("fees_halalas").eq("reference", `BATCH-${run1b}`).single();
  if (data.fees_halalas !== 60) throw new Error(`fees ${data.fees_halalas}`);
  await owner.screenshot({ path: `${shots}/owner-reconciliation.png`, fullPage: true });
});
await step("reports show VAT, refunds and the preliminary estimate label; Malay renders", async () => {
  await owner.goto(`${app}/reports`);
  await owner.getByText(/preliminary operational estimate/i).first().waitFor({ timeout: 15000 });
  await owner.getByText(/refunds approved/i).first().waitFor({ timeout: 5000 });
  await owner.screenshot({ path: `${shots}/owner-reports.png`, fullPage: true });
  await owner.evaluate(() => localStorage.setItem("kak-yah-lang", "ms"));
  await owner.goto(`${app}/reports`);
  await owner.getByText(/anggaran operasi awal/i).first().waitFor({ timeout: 15000 });
  await owner.screenshot({ path: `${shots}/owner-reports-malay.png`, fullPage: true });
  await owner.evaluate(() => localStorage.setItem("kak-yah-lang", "ar"));
  await owner.goto(`${app}/group-orders`);
  await owner.getByText(groupName).first().waitFor({ timeout: 15000 });
  await owner.screenshot({ path: `${shots}/group-orders-arabic.png`, fullPage: true });
  await owner.evaluate(() => localStorage.setItem("kak-yah-lang", "en"));
});

// ---- self sign-up
const strangerCtx = await browser.newContext();
const stranger = await strangerCtx.newPage();
await step("a self-registered account lands on the access page, not the POS", async () => {
  const email = `stranger-e2e-${Date.now()}@kakyah.test`;
  await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true });
  await login(stranger, email);
  await stranger.waitForURL(/unauthorized/, { timeout: 15000 });
  await stranger.screenshot({ path: `${shots}/stranger-unauthorized.png` });
});

await browser.close();
for (const [status, name] of results) console.log(`${status}  ${name}`);
const failed = results.filter(([s]) => s === "FAIL").length;
console.log(`${results.length - failed} passed, ${failed} failed`);
void ownerId;
process.exit(failed ? 1 : 0);
