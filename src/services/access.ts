import { getSupabase } from "@/lib/supabase";

/** Workspaces of Kak Yah Group ERP. Finance and Administration are shared, not businesses. */
export type WorkspaceId = "restaurant" | "catering" | "laundry" | "finance" | "admin";
export type BusinessType = "restaurant" | "catering" | "laundry" | "other";

export interface BusinessAccess {
  id: string;
  code: string;
  name: string;
  /** Owner-configured translations of the name (Phase 3A); empty when not set. */
  name_ar?: string | null;
  name_ms?: string | null;
  business_type: BusinessType;
  active: boolean;
  permissions: string[];
  roles: string[];
}

export interface AccessInfo {
  userId: string;
  name: string;
  email: string;
  active: boolean;
  groupPermissions: string[];
  groupRoles: string[];
  businesses: BusinessAccess[];
  mfaNeededForAdmin: boolean;
}

export const EMPTY_ACCESS: AccessInfo = {
  userId: "",
  name: "",
  email: "",
  active: false,
  groupPermissions: [],
  groupRoles: [],
  businesses: [],
  mfaNeededForAdmin: false,
};

export async function getMyAccess(): Promise<AccessInfo> {
  const { data, error } = await getSupabase().rpc("my_access");
  if (error) throw error;
  const raw = (data ?? {}) as Record<string, unknown>;
  return {
    userId: String(raw.user_id ?? ""),
    name: String(raw.name ?? ""),
    email: String(raw.email ?? ""),
    active: raw.active === true,
    groupPermissions: (raw.group_permissions as string[] | undefined) ?? [],
    groupRoles: (raw.group_roles as string[] | undefined) ?? [],
    businesses: ((raw.businesses as BusinessAccess[] | undefined) ?? []).map((b) => ({
      ...b,
      permissions: b.permissions ?? [],
      roles: b.roles ?? [],
    })),
    mfaNeededForAdmin: raw.mfa_needed_for_admin === true,
  };
}

/** The (first) business of a type that the person may use, if any. */
export function businessOfType(access: AccessInfo, type: BusinessType): BusinessAccess | undefined {
  return access.businesses.find((b) => b.business_type === type && b.active);
}

export function hasBusinessPermission(access: AccessInfo, type: BusinessType, permission: string): boolean {
  return Boolean(businessOfType(access, type)?.permissions.includes(permission));
}

export function hasGroupPermission(access: AccessInfo, permission: string): boolean {
  return access.groupPermissions.includes(permission);
}

export function canUseFinance(access: AccessInfo): boolean {
  return (
    hasGroupPermission(access, "finance.consolidated") ||
    access.businesses.some((b) => b.permissions.includes("finance.reports") || b.permissions.includes("finance.summary"))
  );
}

export function canUseAdmin(access: AccessInfo): boolean {
  return (
    access.groupPermissions.some((p) => p.startsWith("group.")) ||
    access.businesses.some((b) =>
      b.permissions.some((p) => p === "business.users" || p === "business.settings" || p === "business.audit"),
    )
  );
}

export function canEnter(access: AccessInfo, workspace: WorkspaceId): boolean {
  if (workspace === "finance") return canUseFinance(access);
  if (workspace === "admin") return canUseAdmin(access);
  return hasBusinessPermission(access, workspace, "business.access");
}

export const WORKSPACE_ORDER: WorkspaceId[] = ["restaurant", "catering", "laundry", "finance", "admin"];

export function workspacesFor(access: AccessInfo): WorkspaceId[] {
  if (!access.active) return [];
  return WORKSPACE_ORDER.filter((w) => canEnter(access, w));
}

/** The first page of a workspace for this person (cashiers go straight to the POS). */
export function workspaceHome(access: AccessInfo, workspace: WorkspaceId): string {
  if (workspace === "restaurant") {
    if (hasBusinessPermission(access, "restaurant", "restaurant.admin")) return "/restaurant/dashboard";
    if (hasBusinessPermission(access, "restaurant", "restaurant.sell")) return "/restaurant/pos";
    return "/restaurant/kitchen";
  }
  return `/${workspace}`;
}

/** Where to go after sign-in: one workspace opens directly, several show the group home. */
export function landingPath(access: AccessInfo): string {
  const list = workspacesFor(access);
  if (list.length === 0) return "/unauthorized";
  if (list.length === 1) return workspaceHome(access, list[0]);
  return "/workspace";
}

export function workspaceFromPath(pathname: string): WorkspaceId | null {
  const first = pathname.split("/")[1] ?? "";
  return (WORKSPACE_ORDER as string[]).includes(first) ? (first as WorkspaceId) : null;
}
