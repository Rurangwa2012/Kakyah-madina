"use client";

import { useRouter } from "next/navigation";
import { useEffect } from "react";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import type { UserRole } from "@/types";

/**
 * Restaurant page guard. With `need`, the page requires that specific restaurant permission.
 * Otherwise: "owner" pages need restaurant.admin, "cashier" pages restaurant.sell,
 * inventory pages restaurant.inventory (or the legacy per-person inventory flag).
 * The database checks the same permissions on every read and write.
 */
export function RoleGate({
  allow,
  need,
  requireInventory = false,
  children,
}: {
  allow: UserRole[];
  need?: string;
  requireInventory?: boolean;
  children: React.ReactNode;
}) {
  const { loading, profile, firebaseUser, needsMfa } = useAuth();
  const { loading: accessLoading, can, workspaces } = useAccess();
  const { t } = useI18n();
  const router = useRouter();

  const admin = can("restaurant", "restaurant.admin");
  const sell = can("restaurant", "restaurant.sell");
  const stock = can("restaurant", "restaurant.inventory");
  const roleOk = need
    ? can("restaurant", need)
    : (allow.includes("owner") && admin) ||
    (allow.includes("cashier") && sell) ||
    (allow.includes("cashier") && requireInventory && stock);
  const inventoryOk = !requireInventory || admin || stock || (sell && profile?.inventory_access === true);
  const allowed = Boolean(profile?.active) && roleOk && inventoryOk;
  const busy = loading || accessLoading;

  useEffect(() => {
    if (busy) return;
    if (!firebaseUser || needsMfa) {
      router.replace("/login");
      return;
    }
    if (!allowed) router.replace(workspaces.length > 0 ? "/workspace?denied=1" : "/unauthorized");
  }, [busy, firebaseUser, needsMfa, allowed, workspaces.length, router]);

  if (busy) {
    return (
      <div className="flex min-h-[50vh] items-center justify-center text-lg text-[var(--muted)]">
        {t("loadingSession")}
      </div>
    );
  }
  if (needsMfa || !allowed) return null;
  return <>{children}</>;
}
