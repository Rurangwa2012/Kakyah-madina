"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/hooks/useAuth";
import { Button, Card } from "@/components/ui";
import { useI18n } from "@/i18n/I18nProvider";

export default function UnauthorizedPage() {
  const { profile, firebaseUser, profileError, logout } = useAuth();
  const { t } = useI18n();
  const router = useRouter();

  useEffect(() => {
    if (profile?.active) {
      router.replace(profile.role === "owner" ? "/dashboard" : "/pos");
    }
  }, [profile, router]);

  return (
    <div className="flex min-h-screen items-center justify-center p-4">
      <Card className="max-w-xl">
        <h1 className="font-display text-center text-3xl">{t("access.title")}</h1>
        <p className="mt-2 text-center text-[var(--muted)]">
          {profile ? t("access.inactive") : t("access.needDoc")}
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
