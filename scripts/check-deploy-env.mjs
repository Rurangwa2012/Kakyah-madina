// Build-time deployment guard (runs before `next build`). It stops a Vercel preview build from
// being wired to the production database, and a production build from being marked as a test.
// It never prints secret values. Configure in Vercel (all environments):
//   KAKYAH_PRODUCTION_SUPABASE_HOST  host of the production Supabase project (not a secret)
//   NEXT_PUBLIC_APP_ENV              "staging" for Preview, "production" for Production
import { pathToFileURL } from "node:url";

export function checkDeployEnvironment(env) {
  const problems = [];
  const vercel = (env.VERCEL_ENV ?? "").trim();
  const appEnv = (env.NEXT_PUBLIC_APP_ENV ?? "").trim().toLowerCase();
  let host = "";
  try {
    host = env.NEXT_PUBLIC_SUPABASE_URL ? new URL(env.NEXT_PUBLIC_SUPABASE_URL).hostname : "";
  } catch {
    problems.push("NEXT_PUBLIC_SUPABASE_URL is not a valid URL");
  }
  const productionHost = (env.KAKYAH_PRODUCTION_SUPABASE_HOST ?? "").trim().toLowerCase();
  for (const name of Object.keys(env)) {
    if (name.startsWith("NEXT_PUBLIC_") && /SERVICE_ROLE|SECRET|PASSWORD|PRIVATE/.test(name)) {
      problems.push(`${name} would expose a secret to the browser`);
    }
  }
  if (vercel === "preview" || vercel === "development") {
    if (appEnv !== "staging") problems.push(`Vercel ${vercel} builds must set NEXT_PUBLIC_APP_ENV=staging`);
    if (!productionHost) problems.push("Set KAKYAH_PRODUCTION_SUPABASE_HOST so previews can be checked against production");
    else if (host.toLowerCase() === productionHost) problems.push(`Vercel ${vercel} build points at the production Supabase project`);
  }
  if (vercel === "production" && appEnv && appEnv !== "production") {
    problems.push(`Production build is marked NEXT_PUBLIC_APP_ENV=${appEnv}`);
  }
  if (appEnv === "staging" && productionHost && host.toLowerCase() === productionHost) {
    problems.push("A staging build points at the production Supabase project");
  }
  return problems;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const problems = checkDeployEnvironment(process.env);
  if (problems.length > 0) {
    console.error("Deployment environment check failed:\n- " + problems.join("\n- "));
    process.exit(1);
  }
  console.log(`Deployment environment check passed (${process.env.VERCEL_ENV || "not on Vercel"}).`);
}
