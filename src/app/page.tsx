"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { landingPath } from "@/services/access";

export default function HomePage() {
  const { loading, profile, firebaseUser, needsMfa } = useAuth();
  const { access, loading: accessLoading } = useAccess();
  const { t } = useI18n();
  const router = useRouter();

  useEffect(() => {
    if (loading || accessLoading) return;
    if (!firebaseUser || needsMfa) {
      router.replace("/login");
      return;
    }
    router.replace(profile?.active ? landingPath(access) : "/unauthorized");
  }, [loading, accessLoading, firebaseUser, profile, access, needsMfa, router]);

  return <div className="flex min-h-screen items-center justify-center text-[var(--muted)]">{t("opening")}</div>;
}
