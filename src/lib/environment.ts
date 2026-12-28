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

/**
 * A non-production build (local or staging) must never work against a database marked production,
 * and the production build must never work against a test database (staging keys in production).
 * Used by the screens (full-page block) and by the server routes that hold the service role.
 */
export type EnvironmentBlock = "production_data" | "test_data";

export function environmentBlock(build: AppEnvironment, database: AppEnvironment | null): EnvironmentBlock | null {
  if (build !== "production" && database === "production") return "production_data";
  if (build === "production" && (database === "staging" || database === "local")) return "test_data";
  return null;
}
