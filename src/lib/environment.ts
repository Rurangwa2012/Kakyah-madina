/** Which deployment this build belongs to. Set NEXT_PUBLIC_APP_ENV to local, staging or production. */
export type AppEnvironment = "local" | "staging" | "production";

export function buildEnvironment(): AppEnvironment {
  const value = (process.env.NEXT_PUBLIC_APP_ENV ?? "").trim().toLowerCase();
  if (value === "local" || value === "staging" || value === "production") return value;
  // Not set: a build pointed at a local Supabase is local; anything else is treated as production.
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
  return /^https?:\/\/(127\.0\.0\.1|localhost)(:|\/|$)/.test(url) ? "local" : "production";
}

/**
 * Banner state from the build setting and, once signed in, the database's own marker.
 * A disagreement (for example a staging build talking to the production database) is shown as a warning.
 */
export function environmentBanner(
  build: AppEnvironment,
  database: AppEnvironment | null,
): "local" | "staging" | "mismatch" | null {
  if (database && database !== build) return "mismatch";
  if (build === "production") return null;
  return build;
}
