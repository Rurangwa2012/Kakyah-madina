"use client";

import { useRouter } from "next/navigation";
import { useEffect } from "react";
import { AppShell } from "@/components/AppShell";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import type { WorkspaceId } from "@/services/access";

/**
 * Guard for group workspaces (catering, laundry, finance, administration).
 * `allowed` narrows the check further, e.g. a page that needs group.roles.
 */
export function WorkspacePage({
  workspace,
  allowed,
  children,
}: {
  workspace: WorkspaceId;
  allowed?: boolean;
  children: React.ReactNode;
}) {
  const { loading, firebaseUser, needsMfa } = useAuth();
  const access = useAccess();
  const { t } = useI18n();
  const router = useRouter();
  const busy = loading || access.loading;
  const ok = access.canEnter(workspace) && allowed !== false;

  useEffect(() => {
    if (busy) return;
    if (!firebaseUser || needsMfa) {
      router.replace("/login");
      return;
    }
    if (!ok) router.replace(access.workspaces.length > 0 ? "/workspace?denied=1" : "/unauthorized");
  }, [busy, firebaseUser, needsMfa, ok, access.workspaces.length, router]);

  if (busy) {
    return (
      <div className="flex min-h-[50vh] items-center justify-center text-lg text-[var(--muted)]">
        {t("loadingSession")}
      </div>
    );
  }
  if (needsMfa || !ok) return null;
  return <AppShell workspace={workspace}>{children}</AppShell>;
}
