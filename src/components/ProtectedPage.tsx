"use client";

import { AppShell } from "@/components/AppShell";
import { RoleGate } from "@/components/RoleGate";
import type { UserRole } from "@/types";

/** A restaurant page inside the group shell. */
export function ProtectedPage({
  allow,
  need,
  requireInventory = false,
  children,
}: {
  allow: UserRole[];
  /** A specific restaurant permission the page needs (Phase 3A), checked instead of the broad role. */
  need?: string;
  requireInventory?: boolean;
  children: React.ReactNode;
}) {
  return (
    <RoleGate allow={allow} need={need} requireInventory={requireInventory}>
      <AppShell workspace="restaurant">{children}</AppShell>
    </RoleGate>
  );
}
