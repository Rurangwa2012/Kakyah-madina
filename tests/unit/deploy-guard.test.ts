import { describe, expect, it } from "vitest";
import { checkDeployEnvironment } from "../../scripts/check-deploy-env.mjs";

const PROD = "prod-project.supabase.co";
const base = { KAKYAH_PRODUCTION_SUPABASE_HOST: PROD };

describe("deployment guard", () => {
  it("refuses a Vercel preview that points at the production database", () => {
    const problems = checkDeployEnvironment({ ...base, VERCEL_ENV: "preview", NEXT_PUBLIC_APP_ENV: "staging", NEXT_PUBLIC_SUPABASE_URL: `https://${PROD}` });
    expect(problems.join()).toMatch(/points at the production Supabase project/);
  });
  it("refuses a preview that is not marked staging", () => {
    const problems = checkDeployEnvironment({ ...base, VERCEL_ENV: "preview", NEXT_PUBLIC_SUPABASE_URL: "https://staging-project.supabase.co" });
    expect(problems.join()).toMatch(/NEXT_PUBLIC_APP_ENV=staging/);
  });
  it("refuses a preview when the production host is not configured", () => {
    const problems = checkDeployEnvironment({ VERCEL_ENV: "preview", NEXT_PUBLIC_APP_ENV: "staging", NEXT_PUBLIC_SUPABASE_URL: "https://staging-project.supabase.co" });
    expect(problems.join()).toMatch(/KAKYAH_PRODUCTION_SUPABASE_HOST/);
  });
  it("accepts a staging preview on its own database", () => {
    expect(checkDeployEnvironment({ ...base, VERCEL_ENV: "preview", NEXT_PUBLIC_APP_ENV: "staging", NEXT_PUBLIC_SUPABASE_URL: "https://staging-project.supabase.co" })).toEqual([]);
  });
  it("accepts production and local builds, refuses secrets in NEXT_PUBLIC_ variables", () => {
    expect(checkDeployEnvironment({ ...base, VERCEL_ENV: "production", NEXT_PUBLIC_APP_ENV: "production", NEXT_PUBLIC_SUPABASE_URL: `https://${PROD}` })).toEqual([]);
    expect(checkDeployEnvironment({ NEXT_PUBLIC_SUPABASE_URL: "http://127.0.0.1:54321" })).toEqual([]);
    expect(checkDeployEnvironment({ NEXT_PUBLIC_SUPABASE_SERVICE_ROLE_KEY: "x" }).join()).toMatch(/expose a secret/);
  });
});
