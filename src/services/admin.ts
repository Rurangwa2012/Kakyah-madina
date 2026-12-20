import { getSupabase, throwIfError } from "@/lib/supabase";
import type { BusinessType } from "@/services/access";

// Group administration. Every call is checked again inside the database function or by RLS;
// these screens only show what the signed-in person is allowed to see.

export interface Business {
  id: string;
  code: string;
  name: string;
  name_ar: string | null;
  name_ms: string | null;
  description: string;
  business_type: BusinessType;
  legal_entity_id: string | null;
  logo_path: string | null;
  contact_phone: string | null;
  contact_email: string | null;
  address: string | null;
  operating_hours: Record<string, string>;
  active: boolean;
  sort_order: number;
}

export interface Branch {
  id: string;
  business_id: string;
  code: string;
  name: string;
  address: string | null;
  phone: string | null;
  operating_hours: Record<string, string>;
  active: boolean;
}

export interface LegalEntity {
  id: string;
  name: string;
  legal_name_en: string | null;
  legal_name_ar: string | null;
  commercial_registration: string | null;
  vat_registered: boolean;
  vat_number: string | null;
  country: string;
  address: string | null;
  notes: string | null;
  active: boolean;
}

export interface Role {
  id: string;
  code: string;
  name: string;
  scope: "group" | "business";
  business_type: BusinessType | null;
  description: string;
  is_system: boolean;
  active: boolean;
}

export interface Permission {
  code: string;
  scope: "group" | "business";
  workspace: string;
  sensitive: boolean;
  description: string;
}

export interface Membership {
  id: string;
  user_id: string;
  business_id: string | null;
  role_id: string;
  active: boolean;
  granted_by_name: string | null;
  granted_at: number;
  revoked_at: number | null;
}

export interface Employee {
  id: string;
  name: string;
  email: string;
  active: boolean;
  inventory_access: boolean;
  memberships: Membership[];
}

export async function listBusinesses(): Promise<Business[]> {
  const { data, error } = await getSupabase().from("businesses").select("*").order("sort_order");
  throwIfError(error);
  return (data ?? []) as Business[];
}

export async function listBranches(businessId?: string): Promise<Branch[]> {
  let query = getSupabase().from("branches").select("*").order("code");
  if (businessId) query = query.eq("business_id", businessId);
  const { data, error } = await query;
  throwIfError(error);
  return (data ?? []) as Branch[];
}

export async function listLegalEntities(): Promise<LegalEntity[]> {
  const { data, error } = await getSupabase().from("legal_entities").select("*").order("name");
  throwIfError(error);
  return (data ?? []) as LegalEntity[];
}

export async function listRoles(): Promise<Role[]> {
  const { data, error } = await getSupabase().from("roles").select("*").order("scope").order("name");
  throwIfError(error);
  return (data ?? []) as Role[];
}

export async function listPermissions(): Promise<Permission[]> {
  const { data, error } = await getSupabase().from("permissions").select("*").order("code");
  throwIfError(error);
  return (data ?? []) as Permission[];
}

export async function listRolePermissions(): Promise<Array<{ role_id: string; permission_code: string }>> {
  const { data, error } = await getSupabase().from("role_permissions").select("role_id, permission_code");
  throwIfError(error);
  return (data ?? []) as Array<{ role_id: string; permission_code: string }>;
}

/** Employees the caller may manage, with their memberships (RLS decides who is listed). */
export async function listEmployees(): Promise<Employee[]> {
  const supabase = getSupabase();
  const [{ data: people, error: peopleError }, { data: rows, error: rowsError }] = await Promise.all([
    supabase.from("profiles").select("id, name, email, active, inventory_access").order("name"),
    supabase.from("business_memberships").select("*").order("granted_at"),
  ]);
  throwIfError(peopleError);
  throwIfError(rowsError);
  const memberships = (rows ?? []) as Membership[];
  return ((people ?? []) as Omit<Employee, "memberships">[]).map((p) => ({
    ...p,
    memberships: memberships.filter((m) => m.user_id === p.id),
  }));
}

export async function assignMembership(userId: string, businessId: string | null, roleCode: string): Promise<void> {
  const { error } = await getSupabase().rpc("assign_membership", {
    p_user: userId,
    p_business: businessId,
    p_role_code: roleCode,
    p_branch: null,
  });
  throwIfError(error);
}

export async function revokeMembership(membershipId: string, reason: string): Promise<void> {
  const { error } = await getSupabase().rpc("revoke_membership", { p_membership: membershipId, p_reason: reason });
  throwIfError(error);
}

export async function setEmployeeActive(userId: string, active: boolean): Promise<void> {
  const { error } = await getSupabase().rpc("set_employee_active", { p_user: userId, p_active: active });
  throwIfError(error);
}

export async function updateEmployee(userId: string, name: string, inventoryAccess: boolean | null): Promise<void> {
  const { error } = await getSupabase().rpc("update_employee", {
    p_user: userId,
    p_name: name,
    p_inventory_access: inventoryAccess,
  });
  throwIfError(error);
}

/** Creates the login on the server (service role stays on the server) and assigns the first role. */
export async function createEmployee(input: {
  name: string;
  email: string;
  password: string;
  businessId: string | null;
  roleCode: string;
}): Promise<{ id: string }> {
  const { data: session } = await getSupabase().auth.getSession();
  const response = await fetch("/api/employees", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${session.session?.access_token ?? ""}`,
    },
    body: JSON.stringify(input),
  });
  const body = (await response.json().catch(() => ({}))) as { id?: string; error?: string };
  if (!response.ok || !body.id) throw new Error(body.error ?? "Could not create the employee.");
  return { id: body.id };
}

/** Arabic and Malay names of a business, as configured by the owner. Empty clears a name. */
export async function saveBusinessNames(id: string, nameAr: string, nameMs: string): Promise<void> {
  const { error } = await getSupabase().rpc("admin_set_business_names", { p_id: id, p_name_ar: nameAr, p_name_ms: nameMs });
  throwIfError(error);
}

export async function saveBusiness(input: {
  id: string | null;
  code: string;
  name: string;
  description: string;
  business_type: BusinessType;
  legal_entity_id: string | null;
  contact_phone: string;
  contact_email: string;
  address: string;
  operating_hours: Record<string, string>;
  active: boolean;
}): Promise<string> {
  const { data, error } = await getSupabase().rpc("admin_save_business", {
    p_id: input.id,
    p_code: input.code,
    p_name: input.name,
    p_description: input.description,
    p_business_type: input.business_type,
    p_legal_entity_id: input.legal_entity_id,
    p_contact_phone: input.contact_phone,
    p_contact_email: input.contact_email,
    p_address: input.address,
    p_operating_hours: input.operating_hours,
    p_active: input.active,
  });
  throwIfError(error);
  return String(data);
}

export async function saveBranch(input: {
  id: string | null;
  business_id: string;
  code: string;
  name: string;
  address: string;
  phone: string;
  active: boolean;
}): Promise<void> {
  const { error } = await getSupabase().rpc("admin_save_branch", {
    p_id: input.id,
    p_business: input.business_id,
    p_code: input.code,
    p_name: input.name,
    p_address: input.address,
    p_phone: input.phone,
    p_operating_hours: null,
    p_active: input.active,
  });
  throwIfError(error);
}

export async function saveLegalEntity(input: Omit<LegalEntity, "id"> & { id: string | null }): Promise<void> {
  const { error } = await getSupabase().rpc("admin_save_legal_entity", {
    p_id: input.id,
    p_name: input.name,
    p_legal_name_en: input.legal_name_en,
    p_legal_name_ar: input.legal_name_ar,
    p_commercial_registration: input.commercial_registration,
    p_vat_registered: input.vat_registered,
    p_vat_number: input.vat_number,
    p_country: input.country,
    p_address: input.address,
    p_notes: input.notes,
    p_active: input.active,
  });
  throwIfError(error);
}

export async function createRole(input: {
  code: string;
  name: string;
  scope: "group" | "business";
  business_type: BusinessType | null;
  description: string;
}): Promise<void> {
  const { error } = await getSupabase().rpc("admin_create_role", {
    p_code: input.code,
    p_name: input.name,
    p_scope: input.scope,
    p_business_type: input.business_type,
    p_description: input.description,
  });
  throwIfError(error);
}

export async function setRolePermissions(roleCode: string, permissions: string[]): Promise<void> {
  const { error } = await getSupabase().rpc("admin_set_role_permissions", {
    p_role_code: roleCode,
    p_permissions: permissions,
  });
  throwIfError(error);
}

export interface GroupSettings {
  group_name: string;
  require_admin_mfa: boolean;
}

export async function getGroupSettings(): Promise<GroupSettings> {
  const { data, error } = await getSupabase().from("group_settings").select("group_name, require_admin_mfa").maybeSingle();
  throwIfError(error);
  return (data ?? { group_name: "Kak Yah Group", require_admin_mfa: false }) as GroupSettings;
}

export async function saveGroupSettings(groupName: string, requireAdminMfa: boolean): Promise<void> {
  const { error } = await getSupabase().rpc("admin_set_group_settings", {
    p_group_name: groupName,
    p_require_admin_mfa: requireAdminMfa,
  });
  throwIfError(error);
}

export interface ActivityEntry {
  id: string;
  action: string;
  message: string;
  actor_name: string;
  created_at: number;
  business_id: string | null;
  source: string | null;
}

export async function listActivity(businessId: string | "group" | "all", limit = 200): Promise<ActivityEntry[]> {
  let query = getSupabase()
    .from("audit_logs")
    .select("id, action, message, actor_name, created_at, business_id, source")
    .order("created_at", { ascending: false })
    .limit(limit);
  if (businessId === "group") query = query.is("business_id", null);
  else if (businessId !== "all") query = query.eq("business_id", businessId);
  const { data, error } = await query;
  throwIfError(error);
  return (data ?? []) as ActivityEntry[];
}
