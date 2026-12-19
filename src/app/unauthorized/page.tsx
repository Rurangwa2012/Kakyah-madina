"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { LanguageSwitcher } from "@/components/LanguageSwitcher";
import { landingPath } from "@/services/access";
import { Button, Card } from "@/components/ui";
import { useI18n } from "@/i18n/I18nProvider";

export default function UnauthorizedPage() {
  const { profile, firebaseUser, profileError, logout } = useAuth();
  const { access, workspaces, loading } = useAccess();
  const { t } = useI18n();
  const router = useRouter();

  useEffect(() => {
    if (!loading && profile?.active && workspaces.length > 0) router.replace(landingPath(access));
  }, [loading, profile, workspaces.length, access, router]);

  return (
    <div className="flex min-h-screen items-center justify-center p-4">
      <div className="fixed end-4 top-4">
        <LanguageSwitcher />
      </div>
      <Card className="max-w-xl">
        <h1 className="font-display text-center text-3xl">{t("access.title")}</h1>
        <p className="mt-2 text-center text-[var(--muted)]">
          {profile?.active ? t("grp.access.noWorkspace") : profile ? t("access.inactive") : t("access.needDoc")}
        </p>
        {profileError ? <p className="mt-3 text-sm text-red-700">{profileError}</p> : null}

        <p className="mt-5 text-sm">
          {t("access.askOwner")}
        </p>

        {firebaseUser ? (
          <p className="mt-4 break-all rounded-xl bg-[var(--paper)] p-3 font-mono text-xs">{firebaseUser.uid}</p>
        ) : null}

        <div className="mt-5 flex justify-center">
          <Button variant="ghost" onClick={() => void logout()}>
            {t("logout")}
          </Button>
        </div>
      </Card>
    </div>
  );
}
