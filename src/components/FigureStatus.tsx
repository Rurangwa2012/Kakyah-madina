"use client";

import { useI18n } from "@/i18n/I18nProvider";

/**
 * Says whether money figures are a preliminary operational estimate (built from operational records,
 * not reconciled) or a reconciled accounting result (posted to the ledger and in a closed period).
 * Until the Phase 3 ledger exists every figure is preliminary.
 */
export function FigureStatus({ status = "preliminary" }: { status?: "preliminary" | "reconciled" }) {
  const { t } = useI18n();
  const style =
    status === "reconciled"
      ? "bg-emerald-50 text-emerald-800 ring-emerald-200"
      : "bg-amber-50 text-amber-900 ring-amber-200";
  return (
    <span
      data-testid="figure-status"
      data-status={status}
      title={t(`grp.status.${status}Hint`)}
      className={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-xs font-semibold ring-1 ${style}`}
    >
      <span aria-hidden className={`h-1.5 w-1.5 rounded-full ${status === "reconciled" ? "bg-emerald-600" : "bg-amber-500"}`} />
      {t(`grp.status.${status}`)}
    </span>
  );
}
