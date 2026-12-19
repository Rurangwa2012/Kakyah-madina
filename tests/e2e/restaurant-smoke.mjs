// Browser smoke test of the restaurant workflows (LOCAL ONLY, synthetic data).
// Needs: local Supabase (`npx supabase start`), the app built with local env and
// running (`npx next start -p 3100`), and a Chrome/Chromium binary.
//
//   KAKYAH_TEST_SUPABASE_URL=http://127.0.0.1:54321 KAKYAH_TEST_SERVICE_KEY=... \
//   KAKYAH_TEST_APP_URL=http://127.0.0.1:3100 CHROME_PATH=/usr/bin/google-chrome \
//   node tests/e2e/restaurant-smoke.mjs
import { chromium } from "playwright-core";
import { createClient } from "@supabase/supabase-js";
import { mkdirSync } from "node:fs";

const url = process.env.KAKYAH_TEST_SUPABASE_URL;
const app = process.env.KAKYAH_TEST_APP_URL;
for (const value of [url, app]) {
  const host = new URL(value).hostname;
  if (host !== "127.0.0.1" && host !== "localhost") throw new Error(`Refusing non-local host ${host}`);
}
const shots = process.env.SCREENSHOT_DIR ?? "test-results/e2e";
mkdirSync(shots, { recursive: true });
const admin = createClient(url, process.env.KAKYAH_TEST_SERVICE_KEY, { auth: { persistSession: false } });
const PASSWORD = "Synthetic-Test-Pass-2026";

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

const browser = await chromium.launch({ executablePath: process.env.CHROME_PATH ?? "/usr/bin/google-chrome", args: ["--no-sandbox"] });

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
  const { data: pays } = await admin.from("payments").select("amount_halalas, orders!inner(shift_id)").eq("orders.shift_id", shift.id).eq("payment_method", "cash");
  const cash = shift.opening_cash_halalas + pays.reduce((s, p) => s + p.amount_halalas, 0);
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
  await cashier.waitForURL(/unauthorized/, { timeout: 10000 });
});

// ---- owner
const ownerCtx = await browser.newContext({ viewport: { width: 1280, height: 860 } });
const owner = await ownerCtx.newPage();
await step("owner can log in and see the dashboard", async () => {
  await login(owner, "owner-e2e@kakyah.test");
  await owner.waitForURL(/\/dashboard/, { timeout: 15000 });
  await owner.waitForTimeout(1500);
  await owner.screenshot({ path: `${shots}/owner-dashboard.png` });
});
await step("owner sees the MFA set-up card in settings", async () => {
  await owner.goto(`${app}/settings`);
  await owner.getByText(/two-step sign-in/i).first().waitFor({ timeout: 10000 });
  await owner.screenshot({ path: `${shots}/owner-settings-mfa.png`, fullPage: true });
});
await step("existing order is visible to the owner", async () => {
  await owner.goto(`${app}/orders`);
  await owner.getByText(orderNumber).first().waitFor({ timeout: 10000 });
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
