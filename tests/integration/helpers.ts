import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { assertTestTarget } from "../shared/target-guard.mjs";

/**
 * Integration tests run against a local Supabase stack (`npx supabase start`), or a staging
 * project when KAKYAH_TEST_TARGET=staging (tests/shared/target-guard.mjs), with synthetic data.
 * The production host is always refused.
 */
export const env = {
  url: process.env.KAKYAH_TEST_SUPABASE_URL ?? "",
  anonKey: process.env.KAKYAH_TEST_ANON_KEY ?? "",
  serviceKey: process.env.KAKYAH_TEST_SERVICE_KEY ?? "",
  appUrl: process.env.KAKYAH_TEST_APP_URL ?? "",
};

export function assertLocal(): void {
  assertTestTarget([env.url, env.appUrl]);
  if (!env.url || !env.anonKey || !env.serviceKey) {
    throw new Error("Set KAKYAH_TEST_SUPABASE_URL, KAKYAH_TEST_ANON_KEY and KAKYAH_TEST_SERVICE_KEY (local stack).");
  }
}

/**
 * Synthetic users and records may only be written to a database marked local or staging
 * (public.deployment_environment). An unmarked database counts as production and is refused.
 */
export async function assertNotProduction(): Promise<void> {
  const { data, error } = await adminClient().rpc("app_environment");
  if (error) throw new Error(`Cannot read the database environment marker: ${error.message}`);
  if (data !== "local" && data !== "staging") {
    throw new Error(`Refusing to write synthetic test data to a database marked "${String(data)}"`);
  }
}

export function anonClient(): SupabaseClient {
  return createClient(env.url, env.anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
}

export function adminClient(): SupabaseClient {
  return createClient(env.url, env.serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
}

export const PASSWORD = "Synthetic-Test-Pass-2026";

export async function signedIn(email: string): Promise<{ client: SupabaseClient; token: string; id: string }> {
  const client = anonClient();
  const { data, error } = await client.auth.signInWithPassword({ email, password: PASSWORD });
  if (error || !data.session) throw error ?? new Error("no session");
  return { client, token: data.session.access_token, id: data.user.id };
}

export async function ensureUser(
  email: string,
  profile: { role: "owner" | "cashier"; active: boolean; name: string },
): Promise<string> {
  const admin = adminClient();
  const { data: list } = await admin.auth.admin.listUsers({ perPage: 1000 });
  let id = list?.users.find((u) => u.email === email)?.id;
  if (!id) {
    const { data, error } = await admin.auth.admin.createUser({
      email,
      password: PASSWORD,
      email_confirm: true,
      user_metadata: { name: profile.name },
    });
    if (error || !data.user) throw error ?? new Error("createUser failed");
    id = data.user.id;
  }
  const { error } = await admin
    .from("profiles")
    .update({ role: profile.role, active: profile.active, inventory_access: true, name: profile.name })
    .eq("id", id);
  if (error) throw error;
  // Phase 2: restaurant access comes from a business membership.
  const { error: roleError } = await admin.rpc("service_set_restaurant_role", {
    p_user: id,
    p_role_code: profile.active ? (profile.role === "owner" ? "restaurant_owner" : "restaurant_cashier") : null,
  });
  if (roleError) throw roleError;
  return id;
}

/**
 * An account that registered itself (no membership granted). Uses public sign-up when the project allows
 * it; where sign-up is turned off (the secure setting, as on staging) or needs an e-mail confirmation, the
 * same kind of account is created through the admin API. Returns the signed-in client.
 */
export async function selfRegistered(email: string): Promise<SupabaseClient> {
  const client = anonClient();
  const { error } = await client.auth.signUp({ email, password: PASSWORD });
  if (error && !/sign ?ups? not allowed|signups.*disabled/i.test(error.message)) throw error;
  let signIn = await client.auth.signInWithPassword({ email, password: PASSWORD });
  if (signIn.error) {
    const { data: list } = await adminClient().auth.admin.listUsers({ page: 1, perPage: 1000 });
    const existing = list?.users.find((u) => u.email === email);
    const admin = adminClient().auth.admin;
    const result = existing
      ? await admin.updateUserById(existing.id, { email_confirm: true })
      : await admin.createUser({ email, password: PASSWORD, email_confirm: true });
    if (result.error) throw result.error;
    signIn = await client.auth.signInWithPassword({ email, password: PASSWORD });
    if (signIn.error) throw signIn.error;
  }
  return client;
}

export const uniq = () => Math.random().toString(36).slice(2, 10);
