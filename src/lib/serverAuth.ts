import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { NextResponse } from "next/server";
import { getSupabaseAnonKey, getSupabaseUrl } from "@/lib/supabase";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { environmentBlock, buildEnvironment, type AppEnvironment } from "@/lib/environment";

/**
 * Server-route helpers. Permission questions are asked AS THE CALLER (their own token),
 * so the database applies the same membership rules as everywhere else.
 * The service role is used only for what clients may never do (create logins, store files).
 */
export function bearerToken(header: string | null): string {
  return header?.replace(/^Bearer\s+/i, "").trim() ?? "";
}

export function callerClient(token: string): SupabaseClient {
  return createClient(getSupabaseUrl(), getSupabaseAnonKey(), {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
}

/** Shared limit across all server instances (database table), keyed per user and route. */
export async function withinRateLimit(admin: SupabaseClient, key: string, limit: number, windowMs: number): Promise<boolean> {
  const { data, error } = await admin.rpc("hit_rate_limit", { p_key: key, p_limit: limit, p_window_ms: windowMs });
  if (error) return false; // fail closed
  return data === true;
}

export type Caller = { admin: SupabaseClient; user: SupabaseClient; userId: string };

/** Verifies the token and the rate limit; returns an error response or the caller. */
export async function authenticate(
  header: string | null,
  route: string,
  limit: number,
): Promise<Caller | NextResponse> {
  const token = bearerToken(header);
  if (!token) return NextResponse.json({ error: "Not signed in." }, { status: 401 });
  let admin: SupabaseClient;
  try {
    admin = getSupabaseAdmin();
  } catch {
    return NextResponse.json({ error: "Server is not configured." }, { status: 500 });
  }
  const { data: marker } = await admin.rpc("app_environment");
  const block = environmentBlock(buildEnvironment(), (marker as AppEnvironment | null) ?? null);
  if (block) {
    const error = block === "production_data"
      ? "This test deployment is connected to the production database and is blocked."
      : "This production deployment is connected to a test database and is blocked.";
    return NextResponse.json({ error }, { status: 503 });
  }
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) return NextResponse.json({ error: "Invalid session." }, { status: 401 });
  if (!(await withinRateLimit(admin, `${route}:${data.user.id}`, limit, 60_000))) {
    return NextResponse.json({ error: "Too many requests. Wait a moment." }, { status: 429 });
  }
  return { admin, user: callerClient(token), userId: data.user.id };
}
