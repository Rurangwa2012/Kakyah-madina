"use client";

import Link from "next/link";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Card, PageHeader } from "@/components/ui";
import { PendingModule } from "@/components/PendingModule";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";

/** Chefs and kitchen staff: restaurant workspace without the till. Kitchen production is Phase 4. */
export default function KitchenPage() {
  return (
    <WorkspacePage workspace="restaurant">
      <Kitchen />
    </WorkspacePage>
  );
}

function Kitchen() {
  const { t } = useI18n();
  const { can } = useAccess();
  return (
    <div className="space-y-4">
      <PageHeader title={t("grp.kitchen.title")} subtitle={t("grp.kitchen.subtitle")} />
      {can("restaurant", "restaurant.inventory") ? (
        <Card>
          <p className="font-semibold">{t("nav.inventory")}</p>
          <p className="text-sm text-[var(--muted)]">{t("grp.kitchen.stockHint")}</p>
          <Link href="/restaurant/inventory" className="mt-3 inline-block font-semibold text-[var(--spice)]">
            {t("grp.common.open")} →
          </Link>
        </Card>
      ) : null}
      <PendingModule phase={4} items={["grp.kitchen.p1", "grp.kitchen.p2", "grp.kitchen.p3"]} />
    </div>
  );
}
