"use client";

import { Card } from "@/components/ui";
import { useI18n } from "@/i18n/I18nProvider";

/** Clearly marks functionality that is planned but not built yet; shows no figures. */
export function PendingModule({ phase, items }: { phase: number; items: string[] }) {
  const { t } = useI18n();
  return (
    <Card className="border-dashed">
      <div className="flex flex-wrap items-center gap-2">
        <span className="rounded-full bg-amber-100 px-3 py-1 text-xs font-bold text-amber-900">
          {t("grp.pending.badge")}
        </span>
        <span className="text-sm font-semibold text-[var(--muted)]">{t("grp.pending.phase", { phase })}</span>
      </div>
      <p className="mt-3 text-sm text-[var(--muted)]">{t("grp.pending.body")}</p>
      <ul className="mt-3 grid gap-2 sm:grid-cols-2">
        {items.map((key) => (
          <li key={key} className="rounded-xl bg-[var(--paper)] px-3 py-2 text-sm">
            {t(key)}
          </li>
        ))}
      </ul>
    </Card>
  );
}
