import { NextRequest, NextResponse } from "next/server";
import { authenticate } from "@/lib/serverAuth";

/**
 * Creates an employee login and gives it its first role.
 * The caller must be allowed to grant that role in that business (checked by the database,
 * as the caller). The new account has no access until the role is assigned, and nobody can
 * create an account with more permissions than they hold themselves.
 */
export async function POST(req: NextRequest) {
  const caller = await authenticate(req.headers.get("authorization"), "employees", 8);
  if (caller instanceof NextResponse) return caller;

  let body: { name?: unknown; email?: unknown; password?: unknown; businessId?: unknown; roleCode?: unknown };
  try {
    body = (await req.json()) as typeof body;
  } catch {
    return NextResponse.json({ error: "Invalid request." }, { status: 400 });
  }
  const name = String(body.name ?? "").trim();
  const email = String(body.email ?? "").trim().toLowerCase();
  const password = String(body.password ?? "");
  const businessId = body.businessId ? String(body.businessId) : null;
  const roleCode = String(body.roleCode ?? "");
  if (!name || name.length > 120 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || email.length > 254) {
    return NextResponse.json({ error: "Enter a name and a valid email address." }, { status: 400 });
  }
  if (password.length < 10 || password.length > 200) {
    return NextResponse.json({ error: "The temporary password needs at least 10 characters." }, { status: 400 });
  }
  if (!/^[a-z][a-z0-9_]{1,40}$/.test(roleCode)) {
    return NextResponse.json({ error: "Choose a role." }, { status: 400 });
  }

  const { data: allowed, error: checkError } = await caller.user.rpc("can_provision_employee", {
    p_business: businessId,
    p_role_code: roleCode,
  });
  if (checkError || allowed !== true) {
    return NextResponse.json({ error: "You are not allowed to give this role in this business." }, { status: 403 });
  }

  const { data: created, error: createError } = await caller.admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { name },
  });
  if (createError || !created.user) {
    return NextResponse.json({ error: createError?.message ?? "Could not create the login." }, { status: 400 });
  }
  const id = created.user.id;

  // The sign-up trigger made an inactive profile; activate it, then grant the role as the caller.
  const { error: profileError } = await caller.admin
    .from("profiles")
    .update({ name, active: true, inventory_access: false })
    .eq("id", id);
  const { error: grantError } = profileError
    ? { error: profileError }
    : await caller.user.rpc("assign_membership", {
        p_user: id,
        p_business: businessId,
        p_role_code: roleCode,
        p_branch: null,
      });
  if (grantError) {
    // undo the login created a moment ago so no account without a role is left behind
    await caller.admin.auth.admin.deleteUser(id);
    return NextResponse.json({ error: "Could not assign the role." }, { status: 400 });
  }
  return NextResponse.json({ id, email });
}
