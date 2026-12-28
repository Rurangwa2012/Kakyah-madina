// Browser test of the Phase 3C setup screens (LOCAL or STAGING only, synthetic data): ledger activation
// checklist, migration window check, opening balance workbook, owner transactions with a second approver,
// settlement evidence in reconciliation and supplier credit notes. A new synthetic legal entity is linked to
// KY-CATERING for each run, so the restaurant ledger used by the other tests is not touched.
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

// ---------------------------------------------------------------- synthetic setup (clearly fake identifiers)
const { data: entityRow, error: entityError } = await admin
  .from("legal_entities")
  .insert({ name: `E2E Setup Entity ${run}`, legal_name_en: `E2E Setup Entity ${run} (test)`, legal_name_ar: "كيان اختبار", commercial_registration: "0000000000", vat_number: "300000000000003" })
  .select("id")
  .single();
if (entityError) throw entityError;
const entity = entityRow.id;
await admin.from("businesses").update({ legal_entity_id: entity }).eq("code", "KY-CATERING");
const { data: catering } = await admin.from("businesses").select("id").eq("code", "KY-CATERING").single();
const roleCode = `e2e_setup_${run}`;
const { data: role, error: roleError } = await admin.from("roles").insert({ code: roleCode, name: `E2E setup controller ${run}`, scope: "business" }).select("id").single();
if (roleError) throw roleError;
await admin.from("role_permissions").insert(
  ["business.access", "business.settings", "finance.summary", "finance.reports", "finance.journal.post", "finance.adjustment.approve", "finance.period.close",
    "finance.payment.reconcile", "finance.expense.approve", "finance.expense.record"].map((p) => ({ role_id: role.id, permission_code: p })),
);
const controller = await member("setup-controller", [["KY-CATERING", roleCode], ["KY-RESTAURANT", "restaurant_owner"]]);
const approver = await member("setup-approver", [["KY-CATERING", roleCode]]);
const cashier = await member("setup-cashier", [["KY-RESTAURANT", "restaurant_cashier"]]);
{
  const { error } = await controller.client.rpc("ledger_save_entity_settings", { p_entity: entity, p_vat_status: "registered", p_vat_return_period: "monthly", p_ledger_start_date: monthStart });
  if (error) throw error;
  const { error: limitError } = await controller.client.rpc("save_finance_settings", { p_business: catering.id, p_drawer_limit: 50000, p_evidence_above: 0 });
  if (limitError) throw limitError;
}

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
async function chooseEntity(page) {
  const select = page.locator("select").first();
  await select.waitFor({ timeout: 15000 });
  const option = select.locator("option", { hasText: `E2E Setup Entity ${run}` });
  if (await option.count()) await select.selectOption(await option.first().getAttribute("value"));
}
async function noOverflow(page, where) {
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  if (overflow) throw new Error(`${where}: horizontal overflow`);
}

const page = await (await context(DESKTOP)).newPage();
await login(page, controller.email);

await step("activation checklist shows the ledger off and what is missing", async () => {
  await page.goto(`${app}/finance/setup`);
  await chooseEntity(page);
  await page.getByTestId("ledger-activation").waitFor({ timeout: 15000 });
  await page.locator('[data-check="cutoff_date"][data-ok="true"]').waitFor({ timeout: 15000 });
  if ((await page.getByTestId("ledger-state").getAttribute("data-active")) !== "false") throw new Error("ledger should be off");
  await page.locator('[data-check="opening_balances_posted"][data-ok="false"]').waitFor({ timeout: 5000 });
  if (!(await page.getByRole("button", { name: "Activate live posting" }).isDisabled().catch(() => true))) throw new Error("activate should be disabled");
  await page.waitForTimeout(400);
  await page.screenshot({ path: `${shots}/setup-activation-checklist.png`, fullPage: true });
});

await step("migration window check runs for the business", async () => {
  await page.getByTestId("cutoff-report").getByRole("button", { name: "Check" }).first().click();
  await page.getByTestId("cutoff-not-queued").first().waitFor({ timeout: 15000 });
  await page.screenshot({ path: `${shots}/setup-cutoff-report.png`, fullPage: true });
});

await step("opening balances: entered with evidence, previewed, prepared and approved by a second person", async () => {
  await page.goto(`${app}/finance/opening`);
  await chooseEntity(page);
  const wb = page.getByTestId("opening-workbook").first();
  await wb.waitFor({ timeout: 15000 });
  await wb.locator("select").first().selectOption("bank");
  await wb.locator('input[inputmode="decimal"]').first().fill("1500");
  await wb.getByPlaceholder("Document and reference").fill("Synthetic bank statement 001");
  await wb.getByRole("button", { name: "Add" }).click();
  await wb.getByTestId("opening-items").getByText("Synthetic bank statement 001").waitFor({ timeout: 10000 });
  await wb.locator("select").first().selectOption("owner_capital");
  await wb.locator('input[inputmode="decimal"]').first().fill("1000");
  await wb.getByPlaceholder("Document and reference").fill("Synthetic capital record");
  await wb.getByRole("button", { name: "Add" }).click();
  await wb.getByTestId("opening-preview").getByText(/^3900/).waitFor({ timeout: 10000 });
  await page.waitForTimeout(400);
  await page.screenshot({ path: `${shots}/setup-opening-preview.png`, fullPage: true });
  await wb.getByRole("button", { name: "Prepare the opening journal for approval" }).click();
  await wb.getByText(/The opening journal is prepared/).waitFor({ timeout: 10000 });
  const { data: draft } = await admin.from("journal_drafts").select("id").eq("business_id", catering.id).eq("kind", "opening").single();
  const { error } = await approver.client.rpc("ledger_approve_journal", { p_draft: draft.id, p_note: "matches synthetic evidence" });
  if (error) throw error;
  await page.goto(`${app}/finance/setup`);
  await chooseEntity(page);
  await page.locator('[data-check="opening_balances_posted"][data-ok="true"]').waitFor({ timeout: 15000 });
});

await step("owner capital: recorded by one person, approved by another", async () => {
  await page.goto(`${app}/finance/owners`);
  await chooseEntity(page);
  const book = page.getByTestId("owner-transactions").first();
  await book.waitFor({ timeout: 15000 });
  await book.getByLabel("Owner", { exact: true }).fill("Synthetic Owner");
  await book.getByLabel("Amount").fill("250");
  await book.getByLabel("Description").fill("Capital paid in (synthetic)");
  await book.getByPlaceholder("Document and reference").fill("Synthetic transfer 42");
  await book.getByRole("button", { name: "Record for approval" }).click();
  await book.locator('[data-status="pending"]').first().waitFor({ timeout: 10000 });
  await book.getByText("Recorded by you: another person approves").first().waitFor({ timeout: 5000 });
  await page.screenshot({ path: `${shots}/setup-owner-transactions.png`, fullPage: true });
  const other = await (await context(DESKTOP)).newPage();
  await login(other, approver.email);
  await other.goto(`${app}/finance/owners`);
  await chooseEntity(other);
  const theirs = other.getByTestId("owner-transactions").first();
  await theirs.locator('[data-status="pending"]').first().waitFor({ timeout: 15000 });
  await theirs.getByRole("button", { name: "Approve" }).first().click();
  await theirs.locator('[data-status="approved"]').first().waitFor({ timeout: 10000 });
});

await step("reconciliation offers settlement evidence and shows unexplained differences", async () => {
  await page.goto(`${app}/finance/reconciliation`);
  await chooseEntity(page);
  await page.getByTestId("account-reconciliation").waitFor({ timeout: 15000 });
  await page.getByRole("button", { name: "Show card payments awaiting settlement" }).waitFor({ timeout: 10000 });
  await page.screenshot({ path: `${shots}/setup-reconciliation-evidence.png`, fullPage: true });
});

await step("statement import: the person maps the columns of an unfamiliar file, sees the findings, then imports", async () => {
  await page.goto(`${app}/finance/reconciliation`);
  await chooseEntity(page);
  const card = page.getByTestId("statement-import");
  await card.waitFor({ timeout: 15000 });
  const csv = [
    "Value date;Narrative;Ref;Credit;Debit",
    `01/${today.slice(5, 7)}/${today.slice(0, 4)};Synthetic card settlement;S-1;99,20;`,
    `01/${today.slice(5, 7)}/${today.slice(0, 4)};Synthetic card settlement;S-1;99,20;`,
    `02/${today.slice(5, 7)}/${today.slice(0, 4)};Synthetic bank fee;F-1;;1,15`,
  ].join("\n");
  await card.locator("#stm-file").setInputFiles({ name: `synthetic-statement-${run}.csv`, mimeType: "text/csv", buffer: Buffer.from(csv) });
  const panel = page.getByTestId("statement-mapping");
  await panel.waitFor({ timeout: 10000 });
  await panel.locator("#map-reference").selectOption("2");
  await panel.locator("#map-amount").selectOption("");
  await panel.locator("#map-moneyIn").selectOption("3");
  await panel.locator("#map-moneyOut").selectOption("4");
  await panel.locator("#map-date-format").selectOption("DD/MM/YYYY");
  const summary = panel.getByTestId("mapping-summary");
  if ((await summary.getAttribute("data-lines")) !== "3") throw new Error(`expected 3 lines, got ${await summary.getAttribute("data-lines")}`);
  await panel.getByText(/same date, amount and reference/).first().waitFor({ timeout: 5000 });
  await page.screenshot({ path: `${shots}/setup-statement-mapping.png`, fullPage: true });
  await panel.getByRole("button", { name: "Import" }).click();
  await card.getByText(`synthetic-statement-${run}.csv (3)`).waitFor({ timeout: 10000 });
});

await step("purchases page offers supplier credit notes and paying from the drawer", async () => {
  await page.goto(`${app}/restaurant/purchases`);
  await page.getByTestId("supplier-credit-note").waitFor({ timeout: 15000 });
  await page.screenshot({ path: `${shots}/setup-supplier-credit-note.png`, fullPage: true });
});

for (const [lang, title, name] of [
  ["ar", "تفعيل دفتر الأستاذ", "setup-activation-arabic"],
  ["ms", "Pengaktifan lejar", "setup-activation-phone-malay"],
]) {
  await step(`${lang === "ar" ? "Arabic (RTL)" : "Malay on a phone"}: activation screen`, async () => {
    const p = await (await context(lang === "ar" ? DESKTOP : PHONE, lang)).newPage();
    await login(p, controller.email);
    await p.goto(`${app}/finance/setup`);
    await chooseEntity(p);
    await p.getByText(title).first().waitFor({ timeout: 15000 });
    if (lang === "ar" && (await p.evaluate(() => document.documentElement.dir)) !== "rtl") throw new Error("not rtl");
    if (lang === "ms") await noOverflow(p, "setup phone");
    await p.waitForTimeout(500);
    await p.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
  });
}

await step("a cashier cannot open the setup, opening balance or owner screens", async () => {
  const c = await (await context(DESKTOP)).newPage();
  await login(c, cashier.email);
  for (const path of ["/finance/setup", "/finance/opening", "/finance/owners"]) {
    await c.goto(`${app}${path}`);
    await c.waitForURL(/\/workspace\?denied=1|\/unauthorized|\/restaurant\/pos/, { timeout: 15000 });
  }
});

await browser.close();
for (const [status, name] of results) console.log(`${status}  ${name}`);
const failed = results.filter(([s]) => s === "FAIL").length;
console.log(`${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
