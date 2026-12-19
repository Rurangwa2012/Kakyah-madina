"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";
import { usePathname } from "next/navigation";
import { useAuth } from "@/hooks/useAuth";
import { getSupabase } from "@/lib/supabase";
import {
  EMPTY_ACCESS,
  businessOfType,
  canEnter,
  getMyAccess,
  hasBusinessPermission,
  hasGroupPermission,
  workspaceFromPath,
  workspacesFor,
  type AccessInfo,
  type BusinessAccess,
  type BusinessType,
  type WorkspaceId,
} from "@/services/access";

interface AccessState {
  access: AccessInfo;
  /** true until the first answer for the signed-in person has arrived */
  loading: boolean;
  error: string;
  workspaces: WorkspaceId[];
  current: WorkspaceId | null;
  refresh: () => Promise<void>;
  canEnter: (workspace: WorkspaceId) => boolean;
  can: (type: BusinessType, permission: string) => boolean;
  canGroup: (permission: string) => boolean;
  business: (type: BusinessType) => BusinessAccess | undefined;
}

const AccessContext = createContext<AccessState | null>(null);

/**
 * What the signed-in person may open, read from the database (my_access).
 * The screens use it to show only authorised workspaces; the database enforces the same
 * rules on every request, so a stale screen can never read or change more than allowed.
 */
export function AccessProvider({ children }: { children: React.ReactNode }) {
  const { firebaseUser, profile, loading: authLoading } = useAuth();
  const pathname = usePathname();
  const [access, setAccess] = useState<AccessInfo>(EMPTY_ACCESS);
  const [loadedFor, setLoadedFor] = useState<string | null>(null);
  const [error, setError] = useState("");
  const uid = firebaseUser?.uid ?? null;

  const refresh = useCallback(async () => {
    if (!uid) {
      setAccess(EMPTY_ACCESS);
      setLoadedFor(null);
      return;
    }
    try {
      setAccess(await getMyAccess());
      setError("");
    } catch (err) {
      setAccess(EMPTY_ACCESS);
      setError(err instanceof Error ? err.message : "Could not load access");
    } finally {
      setLoadedFor(uid);
    }
  }, [uid]);

  // first load, and again whenever the account row changes (activation, name)
  useEffect(() => {
    if (authLoading) return;
    void refresh();
  }, [authLoading, refresh, profile?.active, profile?.role]);

  // re-check on every navigation and when the window regains focus
  useEffect(() => {
    if (uid) void refresh();
  }, [pathname, uid, refresh]);

  useEffect(() => {
    if (!uid) return;
    const onFocus = () => void refresh();
    window.addEventListener("focus", onFocus);
    const channel = getSupabase()
      .channel(`kak-yah-access-${uid}`)
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "business_memberships", filter: `user_id=eq.${uid}` },
        () => void refresh(),
      )
      .subscribe();
    return () => {
      window.removeEventListener("focus", onFocus);
      void getSupabase().removeChannel(channel);
    };
  }, [uid, refresh]);

  const value = useMemo<AccessState>(
    () => ({
      access,
      loading: authLoading || (Boolean(uid) && loadedFor !== uid),
      error,
      workspaces: workspacesFor(access),
      current: workspaceFromPath(pathname ?? "/"),
      refresh,
      canEnter: (workspace) => access.active && canEnter(access, workspace),
      can: (type, permission) => access.active && hasBusinessPermission(access, type, permission),
      canGroup: (permission) => access.active && hasGroupPermission(access, permission),
      business: (type) => businessOfType(access, type),
    }),
    [access, authLoading, uid, loadedFor, error, pathname, refresh],
  );

  return <AccessContext.Provider value={value}>{children}</AccessContext.Provider>;
}

export function useAccess(): AccessState {
  const ctx = useContext(AccessContext);
  if (!ctx) throw new Error("useAccess must be used within AccessProvider");
  return ctx;
}
