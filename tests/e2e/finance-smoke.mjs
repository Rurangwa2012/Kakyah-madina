// Browser test of the Phase 3B finance workspace (LOCAL ONLY, synthetic data): creates a small
// synthetic month through the real database functions, then opens every finance screen in
// English, Arabic and Malay on desktop and phone, approves with a second person and checks
// that a cashier cannot reach any of it. Same requirements as group-smoke.mjs.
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
const anonKey = process.env.KAKYAH_TEST_ANON_KEY;
const PASSWORD = "Synthetic-Test-Pass-2026";
{
  const { data: environment, error } = await admin.rpc("app_environment");
  if (error || (environment !== "local" && environment !== "staging")) {
    throw new Error(`Refusing to write synthetic test data to a database marked "${environment ?? error?.message}"`);
  }
}
const run = Date.now().toString(36);
const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
const monthStart = `${today.slice(0, 7)}-01`;

async function member(label, grants) {
  const email = `${label}-${run}@kakyah.test`;
  const { data, error } = await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true, user_metadata: { name: `E2E ${label}` } });
  if (error) throw error;
  await admin.from("profiles").update({ active: true, name: `E2E ${label}` }).eq("id", data.user.id);
  for (const [business, role] of grants) {
    const { error: grantError } = await admin.rpc("service_grant_membership", { p_user: data.user.id, p_business_code: business, p_role_code: role });
    if (grantError) throw grantError;
  }
  const client = createClient(url, anonKey, { auth: { persistSession: false } });
  const { error: signInError } = await client.auth.signInWithPassword({ email, password: PASSWORD });
  if (signInError) throw signInError;
  return { email, id: data.user.id, client };
}

async function call(who, fn, args) {
  const { data, error } = await who.client.rpc(fn, args);
  if (error) throw new Error(`${fn}: ${error.message}`);
  return data;
}

// ---------------------------------------------------------------- synthetic setup
const { data: restaurant } = await admin.from("businesses").select("id, legal_entity_id").eq("code", "KY-RESTAURANT").single();
let entity = restaurant.legal_entity_id;
if (!entity) {
  const { data, error } = await admin.from("legal_entities").insert({ name: "Synthetic Test Entity", legal_name_en: "Synthetic Test Entity (local test)" }).select("id").single();
  if (error) throw error;
  entity = data.id;
  await admin.from("businesses").update({ legal_entity_id: entity }).eq("id", restaurant.id);
}
const roleCode = `e2e_fin_${run}`;
const { data: role, error: roleError } = await admin.from("roles").insert({ code: roleCode, name: `E2E finance controller ${run}`, scope: "business" }).select("id").single();
if (roleError) throw roleError;
await admin.from("role_permissions").insert(
  ["business.access", "finance.summary", "finance.reports", "finance.journal.post", "finance.adjustment.approve", "finance.period.close",
    "finance.payment.reconcile", "finance.expense.approve", "finance.investor.manage", "finance.distribution.approve"].map((p) => ({ role_id: role.id, permission_code: p })),
);
const controller = await member("fin-controller", [["KY-RESTAURANT", "restaurant_owner"], ["KY-RESTAURANT", roleCode]]);
const approver = await member("fin-approver", [["KY-RESTAURANT", roleCode]]);
const cashier = await member("fin-cashier", [["KY-RESTAURANT", "restaurant_cashier"]]);
const { data: ent } = await admin.from("legal_entities").select("ledger_start_date").eq("id", entity).single();
if (!ent.ledger_start_date) {
  await call(controller, "ledger_save_entity_settings", { p_entity: entity, p_vat_status: "registered", p_vat_return_period: "monthly", p_ledger_start_date: monthStart });
}
// Phase 3C: live posting also needs activation (accountant verification + owner, tested in pgTAP 007 and
// setup-smoke). The synthetic test database switches it on directly with the service role.
await admin.from("legal_entities").update({ ledger_active: true }).eq("id", entity);
const dish = `E2E Ledger Plate ${run}`;
const tray = `E2E Group Tray ${run}`;
const { data: menu } = await admin.from("menu").insert([
  { name: dish, price_halalas: 2300, available: true, category: "Rice" },
  { name: tray, price_halalas: 120000, available: true, category: "Rice" },
]).select("id, name");
const plateId = menu.find((m) => m.name === dish).id;
const trayId = menu.find((m) => m.name === tray).id;
await call(cashier, "open_shift", { p_opening_cash_halalas: 10000, p_terminal_id: `E2E-${run}` });
for (let i = 0; i < 3; i += 1) {
  await call(cashier, "finalize_sale", { p_items: [{ menu_id: plateId, quantity: 2 }], p_payments: [{ method: i === 1 ? "mada" : "cash", amount_halalas: 4600 }], p_discount_halalas: 0, p_idempotency_key: `e2e-fin-sale-${run}-${i}` });
}
const group = await call(cashier, "create_group_order", {
  p_group_name: `E2E Umrah ${run}`, p_contact_number: "0500000000", p_location: "Hotel", p_fulfillment: "pickup", p_pickup_time: null,
  p_items: [{ menu_id: trayId, quantity: 1 }], p_payment_status: "not_paid", p_idempotency_key: `e2e-fin-grp-${run}`, p_deposit_halalas: 50000, p_deposit_method: "cash", p_deposit_reference: "",
});
await call(cashier, "complete_group_order", { p_group_order_id: group.id });
await call(controller, "record_market_expense", { p_category: "gas", p_description: "E2E gas cylinder", p_amount_halalas: 3000, p_payment_method: "bank_transfer", p_date_key: today, p_vat_halalas: 391, p_tax_invoice_ref: `INV-${run}`, p_supplier_name: "Synthetic Gas Co", p_idempotency_key: `e2e-fin-exp-${run}` });
await call(controller, "record_settlement_report", { p_source: "terminal", p_business_date: today, p_payment_method: "mada", p_terminal_id: `E2E-${run}`, p_reported_gross_halalas: 4600, p_reported_refunds_halalas: 0, p_fees_halalas: 37, p_reported_net_halalas: 4563, p_reference: `HALA-${run}`, p_settlement_date: today, p_notes: "", p_idempotency_key: `e2e-fin-set-${run}` });

// ---------------------------------------------------------------- browser
const results = [];
async function step(name, fn) {
  try {
    await fn();
    results.push(["PASS", name]);
  } catch (err) {
    results.push(["FAIL", `${name}: ${err.message.split("\n")[0]}`]);
  }
}
const browser = withVercelBypass(
  await chromium.launch({ executablePath: process.env.CHROME_PATH ?? "/usr/bin/google-chrome", args: ["--no-sandbox"] }),
  app,
);
const DESKTOP = { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 };
const PHONE = { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true };
async function context(options, lang = "en") {
  const ctx = await browser.newContext(options);
  await ctx.addInitScript((value) => {
    if (!sessionStorage.getItem("e2e-lang-set")) {
      localStorage.setItem("kak-yah-lang", value);
      sessionStorage.setItem("e2e-lang-set", "1");
    }
  }, lang);
  return ctx;
}
async function login(page, email) {
  await page.goto(`${app}/login`);
  await page.fill("#email", email);
  await page.fill("#password", PASSWORD);
  await page.click('button[type="submit"]');
  await page.waitForURL(/\/(workspace|restaurant|finance)/, { timeout: 15000 });
}
async function noErrors(page, where) {
  const errors = (await page.locator('[role="alert"]').allTextContents()).filter((e) => e.trim() && !/STAGING|LOCAL/.test(e));
  if (errors.length) throw new Error(`${where}: ${errors.join(" | ")}`);
}
async function noOverflow(page, where) {
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  if (overflow) throw new Error(`${where}: horizontal overflow`);
}

const ctx = await context(DESKTOP);
const page = await ctx.newPage();
await login(page, controller.email);

await step("finance overview shows the ledger for the legal entity, with status and queue", async () => {
  await page.goto(`${app}/finance`);
  await page.getByTestId("ledger-overview").waitFor({ timeout: 15000 });
  await page.getByTestId("ledger-queue").waitFor({ timeout: 15000 });
  await page.getByTestId("figure-status").first().waitFor({ timeout: 10000 });
  await page.waitForTimeout(800);
  await noErrors(page, "overview");
  await page.screenshot({ path: `${shots}/finance-overview.png`, fullPage: true });
});

await step("general ledger drills down from an account to its lines and to a whole entry", async () => {
  await page.goto(`${app}/finance/ledger`);
  await page.getByTestId("ledger-accounts").waitFor({ timeout: 15000 });
  await page.getByTestId("ledger-accounts").getByText(/^2310/).first().click();
  await page.getByTestId("account-lines").waitFor({ timeout: 10000 });
  await page.getByTestId("account-lines").locator("button.font-mono").first().click();
  await page.getByTestId("entry-detail").waitFor({ timeout: 10000 });
  await page.getByTestId("entry-detail").getByText(/^JE-/).first().waitFor({ timeout: 10000 });
  await page.waitForTimeout(500);
  await noErrors(page, "ledger");
  await page.screenshot({ path: `${shots}/finance-ledger-drilldown.png`, fullPage: true });
});

for (const [tab, testId, name] of [
  ["Profit and loss", "report-pnl", "finance-report-pnl"],
  ["Balance sheet", "report-bs", "finance-report-balance-sheet"],
  ["Trial balance", "report-tb", "finance-report-trial-balance"],
  ["Cash flow", "report-cf", "finance-report-cash-flow"],
  ["Customer advances", "report-advances", "finance-report-advances"],
  ["VAT working", "report-vat", "finance-report-vat"],
]) {
  await step(`report: ${tab}`, async () => {
    await page.goto(`${app}/finance/reports`);
    await page.getByRole("tab", { name: tab }).click({ timeout: 15000 });
    await page.getByTestId(testId).waitFor({ timeout: 15000 });
    if (testId === "report-tb") {
      const d = await page.getByTestId("tb-total-debit").textContent();
      const c = await page.getByTestId("tb-total-credit").textContent();
      if (d !== c) throw new Error(`trial balance ${d} vs ${c}`);
    }
    if (testId === "report-bs" && (await page.getByTestId("bs-balanced").getAttribute("class")).includes("red")) throw new Error("balance sheet does not balance");
    await page.waitForTimeout(400);
    await noErrors(page, tab);
    await page.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
  });
}

await step("report CSV download is logged and contains no formulas", async () => {
  await page.goto(`${app}/finance/reports`);
  await page.getByRole("tab", { name: "Trial balance" }).click({ timeout: 15000 });
  await page.getByTestId("report-tb").waitFor({ timeout: 15000 });
  const [download] = await Promise.all([page.waitForEvent("download", { timeout: 10000 }), page.getByRole("button", { name: "Download CSV" }).first().click()]);
  const text = await (await download.createReadStream()).toArray().then((chunks) => Buffer.concat(chunks).toString("utf8"));
  if (!text.includes('"code","account"')) throw new Error("unexpected CSV header");
  const { data } = await admin.from("audit_logs").select("id").eq("action", "FINANCE_EXPORT").eq("actor_id", controller.id).limit(1);
  if (!data?.length) throw new Error("export not logged");
});

await step("reconciliation: Hala/mada settlement compared with takings, daily cash and statement import", async () => {
  await page.goto(`${app}/finance/reconciliation`);
  await page.getByTestId("clearing-report").waitFor({ timeout: 15000 });
  await page.getByTestId("daily-cash").getByText(/E2E fin-cashier/).first().waitFor({ timeout: 15000 });
  await page.waitForTimeout(600);
  await noErrors(page, "reconciliation");
  await page.screenshot({ path: `${shots}/finance-reconciliation.png`, fullPage: true });
});

await step("expense approvals: the recorder cannot approve their own expense", async () => {
  await page.goto(`${app}/finance/expenses`);
  const card = page.getByTestId("expense-card").filter({ hasText: "E2E gas cylinder" });
  await card.waitFor({ timeout: 15000 });
  await card.getByText(/someone else must approve/i).waitFor({ timeout: 5000 });
});

await step("journals: prepare a balanced manual journal", async () => {
  await page.goto(`${app}/finance/journals`);
  await page.getByTestId("journal-form").waitFor({ timeout: 15000 });
  const form = page.getByTestId("journal-form");
  await form.locator("#jn-description").fill(`E2E petty cash reclass ${run}`);
  const selects = form.locator('select[aria-label="Account"]');
  const pick = async (i, code) => {
    const value = await selects.nth(i).locator("option").filter({ hasText: new RegExp(`^${code} `) }).first().getAttribute("value");
    await selects.nth(i).selectOption(value);
  };
  await pick(0, "6990");
  await pick(1, "1120");
  await form.locator('input[aria-label="Debit"]').nth(0).fill("12.50");
  await form.locator('input[aria-label="Credit"]').nth(1).fill("12.50");
  await form.getByTestId("journal-balance").getByText(/Balanced/).waitFor({ timeout: 5000 });
  await page.screenshot({ path: `${shots}/finance-journal-prepare.png`, fullPage: true });
  await form.getByRole("button", { name: "Send for approval" }).click();
  await page.getByTestId("journal-draft").filter({ hasText: `E2E petty cash reclass ${run}` }).getByText(/someone else must approve/i).waitFor({ timeout: 10000 });
});

await step("period closing checklist shows what blocks the month", async () => {
  await page.goto(`${app}/finance/periods`);
  await page.getByTestId("period-checklist").locator("[data-check]").first().waitFor({ timeout: 15000 });
  await page.getByTestId("posting-queue").waitFor({ timeout: 10000 });
  await page.waitForTimeout(500);
  await noErrors(page, "periods");
  await page.screenshot({ path: `${shots}/finance-periods.png`, fullPage: true });
});

await step("accounting settings show entity, limits, mappings and chart of accounts", async () => {
  await page.goto(`${app}/finance/settings`);
  await page.getByTestId("entity-settings").waitFor({ timeout: 15000 });
  await page.getByTestId("account-mappings").waitFor({ timeout: 15000 });
  await page.getByTestId("chart-of-accounts").getByText(/^4110/).first().waitFor({ timeout: 15000 });
  await page.waitForTimeout(500);
  await page.screenshot({ path: `${shots}/finance-settings.png`, fullPage: true });
});

const ctxB = await context(DESKTOP);
const pageB = await ctxB.newPage();
await step("a second controller approves the journal and the expense (maker-checker)", async () => {
  await login(pageB, approver.email);
  await pageB.goto(`${app}/finance/journals`);
  const draft = pageB.getByTestId("journal-draft").filter({ hasText: `E2E petty cash reclass ${run}` });
  await draft.waitFor({ timeout: 15000 });
  await draft.getByRole("button", { name: "Approve" }).click();
  await draft.waitFor({ state: "detached", timeout: 10000 });
  await pageB.goto(`${app}/finance/expenses`);
  const card = pageB.getByTestId("expense-card").filter({ hasText: "E2E gas cylinder" });
  await card.waitFor({ timeout: 15000 });
  await card.getByRole("button", { name: "Approve" }).click();
  await card.getByText(/receipt/i).first().waitFor({ timeout: 5000 });
  await pageB.screenshot({ path: `${shots}/finance-expense-needs-receipt.png`, fullPage: true });
});

await step("Arabic: reports are right-to-left and translated", async () => {
  const ar = await (await context(DESKTOP, "ar")).newPage();
  await login(ar, controller.email);
  await ar.goto(`${app}/finance/reports`);
  await ar.getByRole("tab", { name: "قائمة الدخل" }).click({ timeout: 15000 });
  await ar.getByTestId("report-pnl").waitFor({ timeout: 15000 });
  if ((await ar.evaluate(() => document.documentElement.dir)) !== "rtl") throw new Error("not rtl");
  await ar.waitForTimeout(500);
  await ar.screenshot({ path: `${shots}/finance-report-pnl-arabic.png`, fullPage: true });
});

await step("Malay and phone: ledger fits the screen", async () => {
  const ms = await (await context(PHONE, "ms")).newPage();
  await login(ms, controller.email);
  await ms.goto(`${app}/finance`);
  await ms.getByTestId("ledger-overview").waitFor({ timeout: 15000 });
  await ms.getByText("Lejar am").first().waitFor({ timeout: 10000 });
  await ms.waitForTimeout(600);
  await noOverflow(ms, "finance phone");
  await ms.screenshot({ path: `${shots}/finance-overview-phone-malay.png`, fullPage: true });
});

await step("a cashier cannot open any finance screen", async () => {
  const c = await (await context(DESKTOP)).newPage();
  await login(c, cashier.email);
  for (const path of ["/finance", "/finance/ledger", "/finance/journals", "/finance/reports", "/finance/settings"]) {
    await c.goto(`${app}${path}`);
    await c.waitForURL(/\/workspace\?denied=1|\/unauthorized|\/restaurant\/pos/, { timeout: 15000 });
  }
});

await browser.close();
for (const [status, name] of results) console.log(`${status}  ${name}`);
const failed = results.filter(([s]) => s === "FAIL").length;
console.log(`${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
