"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { workspaceHome } from "@/services/access";

/** /restaurant opens the right first page for the person's restaurant role. */
export default function RestaurantIndex() {
  const { access, loading, canEnter } = useAccess();
  const { t } = useI18n();
  const router = useRouter();
  useEffect(() => {
    if (loading) return;
    router.replace(canEnter("restaurant") ? workspaceHome(access, "restaurant") : "/workspace?denied=1");
  }, [loading, access, canEnter, router]);
  return <div className="flex min-h-screen items-center justify-center text-[var(--muted)]">{t("opening")}</div>;
}
