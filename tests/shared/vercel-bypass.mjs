// Vercel Preview deployments are protected (Vercel Authentication). When the owner has created a
// "Protection Bypass for Automation" secret and given it to the staging job as VERCEL_AUTOMATION_BYPASS_SECRET,
// every new browser context first asks Vercel for the bypass cookie on the app's domain. The secret is sent
// only to the app URL (never to Supabase) and is never printed. Without the variable nothing changes.
export function withVercelBypass(browser, appUrl, secret = process.env.VERCEL_AUTOMATION_BYPASS_SECRET) {
  if (!secret || !appUrl) return browser;
  const newContext = browser.newContext.bind(browser);
  browser.newContext = async (options) => {
    const ctx = await newContext(options);
    const url = new URL(appUrl);
    url.searchParams.set("x-vercel-protection-bypass", secret);
    url.searchParams.set("x-vercel-set-bypass-cookie", "samesitenone");
    await ctx.request.get(url.toString(), { maxRedirects: 0, failOnStatusCode: false });
    return ctx;
  };
  return browser;
}
