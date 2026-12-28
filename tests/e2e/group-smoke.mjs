// Browser test of the Phase 2 group platform (LOCAL ONLY, synthetic data): group login,
// workspace switching, isolation by URL, administration, password reset, languages and
// screen sizes. Same requirements as restaurant-smoke.mjs; the password-reset step also
// reads the local Supabase mail catcher (Mailpit, http://127.0.0.1:54324).
import { chromium } from "playwright-core";
import { assertTestTarget } from "../shared/target-guard.mjs";
import { withVercelBypass } from "../shared/vercel-bypass.mjs";
import { createClient } from "@supabase/supabase-js";
import { mkdirSync } from "node:fs";

const url = process.env.KAKYAH_TEST_SUPABASE_URL;
const app = process.env.KAKYAH_TEST_APP_URL;
const mail = process.env.KAKYAH_TEST_MAIL_URL ?? "http://127.0.0.1:54324";
assertTestTarget([url, app, mail === "none" ? undefined : mail]);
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
const run = Date.now().toString(36);

async function member(label, grants, extra = {}) {
  const email = `${label}-${run}@kakyah.test`;
  const { data, error } = await admin.auth.admin.createUser({
    email,
    password: PASSWORD,
    email_confirm: true,
    user_metadata: { name: extra.name ?? `E2E ${label}` },
  });
  if (error) throw error;
  await admin.from("profiles").update({ active: true, name: extra.name ?? `E2E ${label}` }).eq("id", data.user.id);
  for (const [business, role] of grants) {
    const { error: grantError } = await admin.rpc("service_grant_membership", {
      p_user: data.user.id,
      p_business_code: business,
      p_role_code: role,
    });
    if (grantError) throw grantError;
  }
  return { email, id: data.user.id };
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

const groupOwner = await member("group-owner", [], { name: "E2E Group Owner" });
{
  const { error } = await admin.rpc("bootstrap_group_owner", { p_email: groupOwner.email, p_allow_additional: true });
  if (error) throw error;
}
const laundryUser = await member("laundry", [["KY-LAUNDRY", "laundry_manager"]], { name: "E2E Laundry Manager" });
const cateringUser = await member("catering", [["KY-CATERING", "catering_employee"]], { name: "E2E Catering Staff" });
const cashierUser = await member("cashier", [["KY-RESTAURANT", "restaurant_cashier"]], { name: "E2E Group Cashier" });
const resetUser = await member("reset", [["KY-LAUNDRY", "laundry_worker"]], { name: "E2E Reset" });
const dish = `E2E Mandi ${run}`;
await admin.from("menu").insert({ name: dish, price_halalas: 2500, available: true, category: "Rice" });

const browser = withVercelBypass(
  await chromium.launch({ executablePath: process.env.CHROME_PATH ?? "/usr/bin/google-chrome", args: ["--no-sandbox"] }),
  app,
);
const DESKTOP = { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 };
const TABLET = { viewport: { width: 820, height: 1180 }, deviceScaleFactor: 2, hasTouch: true };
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

async function login(page, email, password = PASSWORD) {
  await page.goto(`${app}/login`);
  await page.fill("#email", email);
  await page.fill("#password", password);
  await page.click('button[type="submit"]');
}

async function expectDenied(page, path) {
  await page.goto(`${app}${path}`);
  await page.waitForURL(/\/workspace\?denied=1|\/unauthorized/, { timeout: 15000 });
}

// ---------------------------------------------------------------- login screens
await step("login page renders on desktop, tablet and phone (EN, AR, MS)", async () => {
  for (const [name, options, lang] of [
    ["login-desktop", DESKTOP, "en"],
    ["login-tablet-arabic", TABLET, "ar"],
    ["login-phone-malay", PHONE, "ms"],
  ]) {
    const ctx = await context(options, lang);
    const page = await ctx.newPage();
    await page.goto(`${app}/login`);
    await page.locator("#email").waitFor({ timeout: 15000 });
    await page.waitForTimeout(400);
    const dir = await page.evaluate(() => document.documentElement.dir);
    if ((lang === "ar") !== (dir === "rtl")) throw new Error(`${name}: dir=${dir}`);
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
    if (overflow) throw new Error(`${name}: horizontal overflow`);
    await page.screenshot({ path: `${shots}/${name}.png` });
    await ctx.close();
  }
});

// ---------------------------------------------------------------- group owner
const ownerCtx = await context(DESKTOP);
const owner = await ownerCtx.newPage();
await step("1. group owner signs in and lands on the group home with all workspaces", async () => {
  await login(owner, groupOwner.email);
  await owner.waitForURL(/\/workspace/, { timeout: 15000 });
  for (const w of ["restaurant", "catering", "laundry", "finance", "admin"]) {
    await owner.getByTestId(`open-${w}`).waitFor({ timeout: 15000 });
  }
  await owner.waitForTimeout(600);
  await owner.screenshot({ path: `${shots}/workspace-home.png`, fullPage: true });
});
await step("3. workspace switcher moves between businesses without signing in again", async () => {
  await owner.getByTestId("open-restaurant").click();
  await owner.waitForURL(/\/restaurant\/dashboard/, { timeout: 15000 });
  await owner.getByTestId("current-workspace").filter({ hasText: /restaurant/i }).first().waitFor({ timeout: 10000 });
  await owner.waitForTimeout(800);
  await owner.screenshot({ path: `${shots}/workspace-restaurant.png`, fullPage: true });
  for (const [w, path, label] of [
    ["catering", /\/catering/, /catering/i],
    ["laundry", /\/laundry/, /laundry/i],
    ["finance", /\/finance/, /financial management/i],
  ]) {
    await owner.getByTestId("workspace-switcher").first().click();
    await owner.getByTestId(`switch-${w}`).first().click();
    await owner.waitForURL(path, { timeout: 15000 });
    await owner.getByTestId("current-workspace").filter({ hasText: label }).first().waitFor({ timeout: 10000 });
    await owner.waitForTimeout(800);
    await owner.screenshot({ path: `${shots}/workspace-${w}.png`, fullPage: true });
  }
});
await step("finance shows the combined management view with the preliminary label, and no-operations businesses honestly", async () => {
  await owner.goto(`${app}/finance`);
  const scope = owner.locator("#finance-scope");
  await scope.waitFor({ timeout: 15000 });
  const combined = await scope.locator("option").filter({ hasText: /combined management view/i }).first().getAttribute("value");
  await scope.selectOption(combined);
  await owner.getByTestId("finance-consolidated").waitFor({ timeout: 15000 });
  await owner.getByText(/preliminary operational estimate/i).first().waitFor({ timeout: 5000 });
  await owner.getByText(/not consolidated financial statements/i).first().waitFor({ timeout: 5000 });
  await owner.waitForTimeout(500);
  await owner.screenshot({ path: `${shots}/finance-consolidated.png`, fullPage: true });
  const laundryValue = await scope.locator("option").filter({ hasText: /laundry/i }).first().getAttribute("value");
  await scope.selectOption(laundryValue);
  await owner.getByTestId("no-operations").waitFor({ timeout: 10000 });
});
const newEmail = `new-receptionist-${run}@kakyah.test`;
await step("owner creates a laundry receptionist from the employees screen", async () => {
  await owner.goto(`${app}/admin/employees`);
  await owner.getByTestId("employee-table").waitFor({ timeout: 15000 });
  await owner.fill("#emp-name", "E2E New Receptionist");
  await owner.fill("#emp-email", newEmail);
  await owner.fill("#emp-password", "Temp-Pass-12345");
  const laundryOption = await owner.locator("#emp-business option").filter({ hasText: /laundry/i }).first().getAttribute("value");
  await owner.selectOption("#emp-business", laundryOption);
  await owner.selectOption("#emp-role", "laundry_receptionist");
  await owner.getByTestId("create-employee").getByRole("button").last().click();
  await owner.getByTestId(`employee-${newEmail}`).waitFor({ timeout: 15000 });
  await owner.getByTestId(`employee-${newEmail}`).getByText(/receptionist/i).first().waitFor({ timeout: 10000 });
  await owner.waitForTimeout(500);
  await owner.screenshot({ path: `${shots}/admin-employees.png` });
});
await step("roles and permissions screen shows the permission matrix", async () => {
  await owner.goto(`${app}/admin/roles`);
  await owner.getByText(/restaurant cashier/i).first().click({ timeout: 15000 });
  await owner.locator('input[type="checkbox"]').first().waitFor({ timeout: 10000 });
  const box = await owner.locator('input[type="checkbox"]').first().boundingBox();
  if (!box || box.height > 24) throw new Error(`checkbox height ${box?.height}`);
  await owner.waitForTimeout(400);
  await owner.screenshot({ path: `${shots}/admin-roles.png`, fullPage: true });
});
await step("admin overview, businesses, activity and security screens open", async () => {
  for (const [path, name] of [
    ["/admin", "admin-overview"],
    ["/admin/businesses", "admin-businesses"],
    ["/admin/activity", "admin-activity"],
    ["/admin/security", "admin-security"],
  ]) {
    await owner.goto(`${app}${path}`);
    await owner.locator("main h1, main h2").first().waitFor({ timeout: 15000 });
    await owner.waitForTimeout(800);
    const errors = await owner.locator(".text-red-700, .text-red-800").allTextContents();
    if (errors.some((e) => e.trim())) throw new Error(`${path}: ${errors.join(" ")}`);
    await owner.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
  }
});

// ---------------------------------------------------------------- isolation by URL
const laundryCtx = await context(DESKTOP);
const laundry = await laundryCtx.newPage();
await step("5. laundry-only user opens laundry directly and cannot reach restaurant pages by URL", async () => {
  await login(laundry, laundryUser.email);
  await laundry.waitForURL(/\/laundry/, { timeout: 15000 });
  for (const path of ["/restaurant/pos", "/restaurant/dashboard", "/pos", "/restaurant/reports", "/finance", "/admin/employees"]) {
    await expectDenied(laundry, path);
  }
  await laundry.screenshot({ path: `${shots}/laundry-denied-restaurant.png` });
});
const cateringCtx = await context(DESKTOP);
const catering = await cateringCtx.newPage();
await step("6. catering-only user cannot reach laundry, restaurant or finance", async () => {
  await login(catering, cateringUser.email);
  await catering.waitForURL(/\/catering/, { timeout: 15000 });
  for (const path of ["/laundry", "/restaurant/orders", "/finance"]) await expectDenied(catering, path);
});

// ---------------------------------------------------------------- cashier: POS on tablet and phone
const tabletCtx = await context(TABLET);
const tablet = await tabletCtx.newPage();
await step("2. cashier signs in straight to the POS (single workspace, no extra click)", async () => {
  await login(tablet, cashierUser.email);
  await tablet.waitForURL(/\/restaurant\/pos/, { timeout: 15000 });
});
await step("17. POS cards are compact and electronic payment selection is explicit (tablet)", async () => {
  const card = tablet.getByRole("button", { name: new RegExp(dish) }).first();
  await card.waitFor({ timeout: 15000 });
  const box = await card.boundingBox();
  if (!box || box.height > 260) throw new Error(`menu card height ${box?.height}`);
  await card.click();
  const methods = tablet.getByTestId("payment-methods");
  await methods.waitFor({ timeout: 5000 });
  const mada = methods.locator('[data-method="mada"]');
  if ((await mada.count()) > 0) {
    await mada.click();
    if ((await mada.getAttribute("aria-checked")) !== "true") throw new Error("mada not selected");
    await tablet.getByRole("button", { name: /pay & print.*mada/i }).waitFor({ timeout: 5000 });
  }
  await tablet.screenshot({ path: `${shots}/pos-tablet.png` });
});
await step("7. cashier cannot open finance or administration", async () => {
  await expectDenied(tablet, "/finance");
  await expectDenied(tablet, "/admin/employees");
});
const phoneCtx = await context(PHONE);
const phone = await phoneCtx.newPage();
await step("24. phone layout: POS and group home fit the screen", async () => {
  await login(phone, cashierUser.email);
  await phone.waitForURL(/\/restaurant\/pos/, { timeout: 15000 });
  await phone.getByText(dish).first().waitFor({ timeout: 15000 });
  await phone.waitForTimeout(500);
  const overflow = await phone.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  if (overflow) throw new Error("POS overflows horizontally on a phone");
  await phone.screenshot({ path: `${shots}/pos-phone.png` });
});
const ownerPhoneCtx = await context(PHONE, "ar");
const ownerPhone = await ownerPhoneCtx.newPage();
await step("23. group home in Arabic on a phone, administration in Malay", async () => {
  await login(ownerPhone, groupOwner.email);
  await ownerPhone.waitForURL(/\/workspace/, { timeout: 15000 });
  await ownerPhone.getByTestId("open-laundry").waitFor({ timeout: 15000 });
  if ((await ownerPhone.evaluate(() => document.documentElement.dir)) !== "rtl") throw new Error("not RTL");
  await ownerPhone.getByText("المغسلة").first().waitFor({ timeout: 5000 });
  await ownerPhone.waitForTimeout(500);
  await ownerPhone.screenshot({ path: `${shots}/workspace-home-phone-arabic.png`, fullPage: true });
  await owner.evaluate(() => localStorage.setItem("kak-yah-lang", "ms"));
  await owner.goto(`${app}/admin/employees`);
  await owner.getByText("Pekerja & akses").first().waitFor({ timeout: 15000 });
  await owner.waitForTimeout(500);
  await owner.screenshot({ path: `${shots}/admin-employees-malay.png` });
  await owner.evaluate(() => localStorage.setItem("kak-yah-lang", "en"));
});

// ---------------------------------------------------------------- Phase 3A
await step("3A. the local environment banner is shown and figures carry the preliminary label", async () => {
  await owner.goto(`${app}/workspace`);
  const banner = owner.getByTestId("environment-banner");
  await banner.waitFor({ timeout: 15000 });
  if (!/LOCAL DEVELOPMENT/.test(await banner.innerText())) throw new Error("banner does not say local");
  await owner.getByTestId("figure-status").first().waitFor({ timeout: 15000 });
  await owner.screenshot({ path: `${shots}/environment-banner-workspace.png` });
});

const cateringAr = "كاك ياه للتموين (اختبار)";
await step("3A. a translated business name is saved and shown in Arabic; the registered name is unchanged", async () => {
  await owner.goto(`${app}/admin/businesses`);
  await owner.getByRole("button", { name: /KY-CATERING/ }).click();
  const form = owner.getByTestId("business-form");
  await form.getByText("KY-CATERING").waitFor({ timeout: 10000 });
  await form.locator("#biz-name-ar").fill(cateringAr);
  await form.locator("button[type=submit]").click();
  await owner.getByText("Business saved.").first().waitFor({ timeout: 10000 });
  await owner.screenshot({ path: `${shots}/admin-business-translated-name.png`, fullPage: true });
  await ownerPhone.goto(`${app}/workspace`);
  await ownerPhone.getByText(cateringAr).first().waitFor({ timeout: 15000 });
  await ownerPhone.screenshot({ path: `${shots}/workspace-home-phone-arabic-translated.png`, fullPage: true });
  const { data } = await admin.from("businesses").select("name").eq("code", "KY-CATERING").single();
  if (data?.name !== "Kak Yah Catering") throw new Error(`registered name changed: ${data?.name}`);
});

await step("3A. a cashier sees no menu, dashboard, reports, expenses or reconciliation", async () => {
  for (const path of ["/restaurant/menu", "/restaurant/dashboard", "/restaurant/reports", "/restaurant/expenses", "/restaurant/reconciliation"]) {
    await expectDenied(tablet, path);
  }
});

// ---------------------------------------------------------------- revocation and deactivation
const newCtx = await context(DESKTOP);
const newcomer = await newCtx.newPage();
await step("10. revoking access in the employees screen blocks the employee on the next navigation", async () => {
  await login(newcomer, newEmail, "Temp-Pass-12345");
  await newcomer.waitForURL(/\/laundry/, { timeout: 15000 });
  await owner.goto(`${app}/admin/employees`);
  const row = owner.getByTestId(`employee-${newEmail}`);
  await row.waitFor({ timeout: 15000 });
  await row.getByRole("button", { name: /revoke/i }).first().click();
  await row.getByText(/no access/i).first().waitFor({ timeout: 10000 });
  await newcomer.goto(`${app}/laundry`);
  await newcomer.waitForURL(/\/unauthorized/, { timeout: 15000 });
  await newcomer.screenshot({ path: `${shots}/revoked-unauthorized.png` });
});
await step("9. a deactivated employee is blocked", async () => {
  await owner.goto(`${app}/admin/employees`);
  const row = owner.getByTestId(`employee-${laundryUser.email}`);
  await row.waitFor({ timeout: 15000 });
  await row.getByRole("button", { name: /^deactivate$/i }).click();
  await row.getByText(/inactive/i).first().waitFor({ timeout: 10000 });
  await laundry.goto(`${app}/laundry`);
  await laundry.waitForURL(/\/unauthorized|\/login/, { timeout: 15000 });
  const fresh = await (await context(DESKTOP)).newPage();
  await login(fresh, laundryUser.email);
  await fresh.waitForURL(/\/unauthorized|\/login/, { timeout: 15000 });
  if (/\/laundry/.test(fresh.url())) throw new Error("deactivated user reached laundry");
});

// ---------------------------------------------------------------- password recovery
// On staging (KAKYAH_TEST_MAIL_URL=none) no e-mail is sent to synthetic addresses: the recovery link
// comes from the Auth admin API instead, and the reset page itself is tested the same way.
const viaMail = mail !== "none";
await step(viaMail ? "password reset by email link (local mail catcher)" : "password reset link (admin-generated, no e-mail sent)", async () => {
  if (viaMail) await fetch(`${mail}/api/v1/messages`, { method: "DELETE" }).catch(() => undefined);
  const ctx = await context(DESKTOP);
  const page = await ctx.newPage();
  let link = "";
  if (viaMail) {
    await page.goto(`${app}/login`);
    await page.getByRole("button", { name: /forgot password/i }).click();
    await page.fill("#email", resetUser.email);
    await page.click('button[type="submit"]');
    await page.getByText(/reset link is on its way/i).waitFor({ timeout: 10000 });
  } else {
    const { data, error } = await admin.auth.admin.generateLink({
      type: "recovery", email: resetUser.email, options: { redirectTo: `${app}/reset-password` },
    });
    if (error) throw error;
    link = data.properties.action_link;
  }
  for (let i = 0; i < 30 && !link; i += 1) {
    await page.waitForTimeout(500);
    const list = await (await fetch(`${mail}/api/v1/messages`)).json();
    const message = list.messages?.find((m) => m.To?.some((to) => to.Address === resetUser.email));
    if (message) {
      const body = await (await fetch(`${mail}/api/v1/message/${message.ID}`)).json();
      link = (body.Text.match(/https?:\/\/\S+/) ?? [""])[0].replace(/&amp;/g, "&").replace(/[)>\]]+$/, "");
    }
  }
  if (!link) throw new Error("no reset email arrived");
  await page.goto(link);
  await page.waitForURL(/\/reset-password/, { timeout: 15000 });
  const inputs = page.locator('input[type="password"]');
  await inputs.first().waitFor({ timeout: 10000 });
  await inputs.nth(0).fill("Brand-New-Pass-2026");
  await inputs.nth(1).fill("Brand-New-Pass-2026");
  await page.locator('button[type="submit"]').click();
  await page.getByText(/password changed/i).waitFor({ timeout: 10000 });
  const again = await (await context(DESKTOP)).newPage();
  await login(again, resetUser.email, "Brand-New-Pass-2026");
  await again.waitForURL(/\/laundry/, { timeout: 15000 });
});

await browser.close();
for (const [status, name] of results) console.log(`${status}  ${name}`);
const failed = results.filter(([s]) => s === "FAIL").length;
console.log(`${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
