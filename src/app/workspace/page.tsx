"use client";

import { FigureStatus } from "@/components/FigureStatus";
import { businessName } from "@/utils/businessName";
import Link from "next/link";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { LanguageSwitcher } from "@/components/LanguageSwitcher";
import { WorkspaceIcon } from "@/components/WorkspaceIcon";
import { Card } from "@/components/ui";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { workspaceHome, type WorkspaceId } from "@/services/access";
import { getFinancialReport, type FinancialReport } from "@/services/finance";
import { toDateKey } from "@/utils/date";
import { formatSar } from "@/utils/money";

/** Kak Yah Group home: the workspaces this person may open, with real figures only. */
export default function WorkspaceHomePage() {
  const { loading, firebaseUser, needsMfa, profile, logout } = useAuth();
  const access = useAccess();
  const { t } = useI18n();
  const router = useRouter();
  const [denied, setDenied] = useState(false);

  useEffect(() => {
    setDenied(new URLSearchParams(window.location.search).get("denied") === "1");
  }, []);

  useEffect(() => {
    if (loading || access.loading) return;
    if (!firebaseUser || needsMfa) router.replace("/login");
    else if (!profile?.active || access.workspaces.length === 0) router.replace("/unauthorized");
  }, [loading, access.loading, firebaseUser, needsMfa, profile, access.workspaces.length, router]);

  if (loading || access.loading || !profile?.active) {
    return <div className="flex min-h-screen items-center justify-center text-[var(--muted)]">{t("loadingSession")}</div>;
  }

  return (
    <div className="min-h-screen">
      <header className="bg-[var(--ink)] text-[var(--panel)]">
        <div className="mx-auto flex max-w-6xl items-center justify-between gap-4 px-4 py-4 sm:px-6">
          <div>
            <p className="text-[11px] font-semibold tracking-[0.3em] text-[var(--gold)]">KAK YAH GROUP</p>
            <p className="font-display text-xl text-white">{t("grp.brand.erp")}</p>
          </div>
          <div className="flex items-center gap-2">
            <LanguageSwitcher />
            <button
              type="button"
              onClick={() => void logout()}
              className="min-h-10 rounded-xl bg-white/10 px-3 text-sm font-semibold text-white hover:bg-white/15"
            >
              {t("logout")}
            </button>
          </div>
        </div>
        <div className="mx-auto max-w-6xl px-4 pb-8 pt-4 sm:px-6">
          <h1 className="font-display text-3xl text-white sm:text-4xl">{t("grp.home.welcome", { name: profile.name })}</h1>
          <p className="mt-1 text-[#e4d3bd]">{t("grp.home.subtitle")}</p>
        </div>
      </header>
      <main className="mx-auto max-w-6xl space-y-4 px-4 py-6 sm:px-6">
        {denied ? (
          <p role="alert" className="rounded-2xl border border-amber-300 bg-amber-50 p-4 text-sm text-amber-900">
            {t("grp.home.denied")}
          </p>
        ) : null}
        {access.access.mfaNeededForAdmin ? (
          <p role="status" className="rounded-2xl border border-amber-300 bg-amber-50 p-4 text-sm text-amber-900">
            {t("grp.home.mfaNeeded")}
          </p>
        ) : null}
        <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-3" data-testid="workspace-cards">
          {access.workspaces.map((w) => (
            <WorkspaceCard key={w} workspace={w} />
          ))}
        </div>
      </main>
    </div>
  );
}

function WorkspaceCard({ workspace }: { workspace: WorkspaceId }) {
  const { access, business, can } = useAccess();
  const { t, locale } = useI18n();
  const name =
    workspace === "restaurant" || workspace === "catering" || workspace === "laundry"
      ? businessName(business(workspace), locale)
      : t(`grp.workspace.${workspace}Hint`);
  return (
    <Link
      href={workspaceHome(access, workspace)}
      data-testid={`open-${workspace}`}
      className="group block rounded-3xl focus:outline-none focus-visible:ring-4 focus-visible:ring-[var(--gold)]"
    >
      <Card className="h-full p-5 transition-shadow group-hover:shadow-md">
        <div className="flex items-start gap-4">
          <WorkspaceIcon workspace={workspace} className="h-12 w-12 shrink-0" />
          <div className="min-w-0">
            <h2 className="font-display text-2xl">{t(`grp.workspace.${workspace}`)}</h2>
            <p className="truncate text-sm text-[var(--muted)]">{name}</p>
          </div>
        </div>
        <div className="mt-4 text-sm">
          {workspace === "restaurant" ? (
            can("restaurant", "restaurant.admin") ? (
              <RestaurantToday />
            ) : (
              <p className="text-[var(--muted)]">{t("grp.home.restaurantStaff")}</p>
            )
          ) : workspace === "catering" || workspace === "laundry" ? (
            <p className="inline-block rounded-full bg-amber-100 px-3 py-1 text-xs font-bold text-amber-900">
              {t("grp.pending.badge")} · {t("grp.pending.phase", { phase: workspace === "catering" ? 5 : 6 })}
            </p>
          ) : workspace === "finance" ? (
            <p className="text-[var(--muted)]">{t("grp.home.financeHint")}</p>
          ) : (
            <p className="text-[var(--muted)]">{t("grp.home.adminHint")}</p>
          )}
        </div>
        <p className="mt-4 text-sm font-bold text-[var(--spice)]">{t("grp.common.open")} →</p>
      </Card>
    </Link>
  );
}

/** Today's restaurant figures from recorded transactions (owner-level access only). */
function RestaurantToday() {
  const { t } = useI18n();
  const [report, setReport] = useState<FinancialReport | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    const today = toDateKey();
    getFinancialReport(today, today)
      .then(setReport)
      .catch(() => setFailed(true));
  }, []);
  if (failed) return <p className="text-[var(--muted)]">—</p>;
  if (!report) return <p className="text-[var(--muted)]">{t("loading")}</p>;
  return (
    <dl className="grid grid-cols-2 gap-3">
      <div className="col-span-2">
        <FigureStatus />
      </div>
      <div>
        <dt className="text-xs text-[var(--muted)]">{t("grp.home.todayNet")}</dt>
        <dd className="font-display text-lg tabular-nums">{formatSar(report.net_sales_ex_vat_halalas)}</dd>
      </div>
      <div>
        <dt className="text-xs text-[var(--muted)]">{t("grp.home.todayOrders")}</dt>
        <dd className="font-display text-lg tabular-nums">{report.pos_sales.orders}</dd>
      </div>
      <div className="col-span-2">
        <dt className="text-xs text-[var(--muted)]">{t("fin.report.pendingRefunds")}</dt>
        <dd className="font-semibold tabular-nums">
          {report.refunds.pending_count} · {formatSar(report.refunds.pending_halalas)}
        </dd>
      </div>
    </dl>
  );
}
