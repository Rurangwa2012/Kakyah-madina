"use client";

import { businessName } from "@/utils/businessName";
import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { FinancialSummary } from "@/components/FinancialSummary";
import { Card } from "@/components/ui";
import {
  Amount,
  ErrorText,
  FinanceSection,
  ReportStatus,
  ScopeFilters,
  accountName,
  errorMessage,
  useLedgerScope,
} from "@/components/finance/ledgerUi";
import { getDashboard, type Dashboard } from "@/services/ledger";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  getBusinessReport,
  getConsolidatedReport,
  getFinanceSummary,
  type BusinessReport,
  type ConsolidatedReport,
  type FinanceSummary,
  type FinancialReport,
} from "@/services/finance";
import { rangeForFilter, toDateKey, type DateFilter } from "@/utils/date";
import { formatSar } from "@/utils/money";

export default function FinancePage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={[]} title={t("grp.finance.title")} subtitle={t("led.overview.subtitle")}>
      <LedgerOverview />
      <Finance />
    </FinanceSection>
  );
}

/** General ledger at a glance for the chosen legal entity (Phase 3B). */
function LedgerOverview() {
  const { t, locale } = useI18n();
  const scope = useLedgerScope();
  const [data, setData] = useState<Dashboard | null>(null);
  const [error, setError] = useState("");
  const entityId = scope.entity?.id;
  const businessId = scope.business?.id ?? null;
  const canSee = Boolean(scope.entity?.can.includes("finance.reports") || scope.business?.can.includes("finance.reports") ||
    scope.entity?.businesses.some((b) => b.can.includes("finance.reports")));
  useEffect(() => {
    setData(null);
    if (!entityId || !canSee) return;
    getDashboard(entityId, businessId)
      .then((d) => {
        setData(d);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [entityId, businessId, canSee]);
  if (!scope.data) return <ScopeFilters scope={scope} withBranch={false} />;
  if (scope.data.entities.length === 0) return <ScopeFilters scope={scope} withBranch={false} />;
  const queueProblems = (data?.queue.failed ?? 0) + (data?.queue.blocked ?? 0);
  return (
    <section className="space-y-3" data-testid="ledger-overview">
      <h3 className="font-display text-xl">{t("led.overview.title")}</h3>
      <ScopeFilters scope={scope} withBranch={false} />
      <ErrorText error={error} />
      {scope.entity && !scope.entity.ledger_start_date ? (
        <Card className="border-2 border-[var(--gold)] bg-[#fff6dc]" data-testid="ledger-inactive">
          <p className="font-semibold">{t("led.overview.inactive")}</p>
          <p className="mt-1 text-sm text-[var(--muted)]">{t("led.overview.inactiveHint")}</p>
        </Card>
      ) : null}
      {data ? (
        <>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <p className="text-sm font-semibold">{t("led.overview.thisMonth")}</p>
            <ReportStatus status={data.month_status} />
          </div>
          <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
            {(
              [
                ["led.pnl.netRevenue", data.month.net_revenue],
                ["led.pnl.grossProfit", data.month.gross_profit],
                ["led.pnl.operatingExpenses", data.month.operating_expenses],
                ["led.pnl.netResult", data.month.net_result],
              ] as Array<[string, number]>
            ).map(([label, value]) => (
              <Card key={label}>
                <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{t(label)}</p>
                <p className="font-display mt-1 text-2xl">
                  <Amount value={value} />
                </p>
              </Card>
            ))}
          </div>
          <div className="grid gap-3 lg:grid-cols-3">
            <Card>
              <p className="text-sm font-semibold">{t("led.overview.cash")}</p>
              <ul className="mt-2 space-y-1 text-sm">
                {data.cash.map((c) => (
                  <li key={c.code} className="flex justify-between gap-2">
                    <span>
                      {c.code} {accountName(c, locale)}
                    </span>
                    <Amount value={c.balance} />
                  </li>
                ))}
              </ul>
            </Card>
            <Card className={queueProblems > 0 ? "border-2 border-red-300" : undefined} data-testid="ledger-queue">
              <p className="text-sm font-semibold">{t("led.overview.queue")}</p>
              <p className="mt-2 text-sm">
                {t("led.overview.queueCounts", {
                  posted: data.queue.posted ?? 0,
                  failed: data.queue.failed ?? 0,
                  blocked: data.queue.blocked ?? 0,
                })}
              </p>
              {queueProblems > 0 ? (
                <Link href="/finance/periods#queue" className="mt-2 inline-block text-sm font-semibold text-[var(--spice)] underline">
                  {t("led.overview.queueOpen")}
                </Link>
              ) : null}
            </Card>
            <Card>
              <p className="text-sm font-semibold">{t("led.overview.waiting")}</p>
              <ul className="mt-2 space-y-1 text-sm">
                <li>
                  <Link href="/finance/journals" className="underline">
                    {t("led.overview.pendingJournals", { count: data.pending_journals })}
                  </Link>
                </li>
                <li>
                  <Link href="/finance/expenses" className="underline">
                    {t("led.overview.pendingExpenses", { count: data.pending_expenses })}
                  </Link>
                </li>
              </ul>
            </Card>
          </div>
        </>
      ) : null}
    </section>
  );
}

type Scope = { kind: "business"; id: string; full: boolean } | { kind: "consolidated" };

/** Operational figures per authorised business (from sales records, not from the ledger). */
function Finance() {
  const { t, locale } = useI18n();
  const { access, canGroup } = useAccess();
  const options = useMemo(() => {
    const list: Array<{ key: string; label: string; scope: Scope }> = access.businesses
      .filter((b) => b.permissions.includes("finance.reports") || b.permissions.includes("finance.summary"))
      .map((b) => ({
        key: b.id,
        label: businessName(b, locale),
        scope: { kind: "business", id: b.id, full: b.permissions.includes("finance.reports") },
      }));
    if (canGroup("finance.consolidated")) {
      list.push({ key: "consolidated", label: t("led.combined.label"), scope: { kind: "consolidated" } });
    }
    return list;
  }, [access.businesses, canGroup, t, locale]);
  const [selected, setSelected] = useState("");
  const [filter, setFilter] = useState<DateFilter>("month");
  const range = rangeForFilter(filter);
  const from = toDateKey(new Date(range.start));
  const to = toDateKey(new Date(range.end));
  const current = options.find((o) => o.key === selected) ?? options[0];

  return (
    <section className="space-y-3">
      <h3 className="font-display text-xl">{t("led.overview.operational")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.overview.operationalHint")}</p>
      <div className="flex flex-wrap items-end gap-3">
        <div className="min-w-64">
          <label htmlFor="finance-scope">{t("grp.finance.scope")}</label>
          <select id="finance-scope" value={current?.key ?? ""} onChange={(e) => setSelected(e.target.value)}>
            {options.map((o) => (
              <option key={o.key} value={o.key}>
                {o.label}
              </option>
            ))}
          </select>
        </div>
        <div role="group" aria-label={t("grp.report.period")} className="inline-flex rounded-2xl bg-white p-1 ring-1 ring-[var(--line)]">
          {(["today", "week", "month"] as DateFilter[]).map((key) => (
            <button
              key={key}
              type="button"
              aria-pressed={filter === key}
              onClick={() => setFilter(key)}
              className={
                filter === key
                  ? "min-h-10 rounded-xl bg-[var(--spice)] px-4 text-sm font-bold text-white"
                  : "min-h-10 rounded-xl px-4 text-sm font-semibold hover:bg-[var(--paper)]"
              }
            >
              {t(key)}
            </button>
          ))}
        </div>
      </div>
      {current ? <ScopeView scope={current.scope} from={from} to={to} /> : null}
    </section>
  );
}

function ScopeView({ scope, from, to }: { scope: Scope; from: string; to: string }) {
  const { t } = useI18n();
  const [report, setReport] = useState<BusinessReport | null>(null);
  const [summary, setSummary] = useState<FinanceSummary | null>(null);
  const [consolidated, setConsolidated] = useState<ConsolidatedReport | null>(null);
  const [error, setError] = useState("");
  const key = scope.kind === "business" ? `${scope.id}:${scope.full}` : "consolidated";

  useEffect(() => {
    setReport(null);
    setSummary(null);
    setConsolidated(null);
    setError("");
    const fail = (err: unknown) => setError(err instanceof Error ? err.message : "error");
    if (scope.kind === "consolidated") getConsolidatedReport(from, to).then(setConsolidated).catch(fail);
    else if (scope.full) getBusinessReport(scope.id, from, to).then(setReport).catch(fail);
    else getFinanceSummary(scope.id, from, to).then(setSummary).catch(fail);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, from, to]);

  if (error) return <p className="text-sm text-red-700">{error}</p>;
  if (consolidated) return <Consolidated data={consolidated} />;
  if (report?.status === "no_operations" || summary?.status === "no_operations") return <NoOperations />;
  if (report) return <FinancialSummary report={report as FinancialReport} />;
  if (summary) return <SummaryOnly data={summary} />;
  return <p className="text-sm text-[var(--muted)]">{t("loading")}</p>;
}

function NoOperations() {
  const { t } = useI18n();
  return (
    <Card data-testid="no-operations">
      <p className="font-semibold">{t("grp.finance.noOperations")}</p>
      <p className="mt-1 text-sm text-[var(--muted)]">{t("grp.finance.noOperationsHint")}</p>
    </Card>
  );
}

function SummaryOnly({ data }: { data: FinanceSummary }) {
  const { t } = useI18n();
  const rows: Array<[string, number | undefined]> = [
    ["fin.report.netExVat", data.net_sales_ex_vat_halalas],
    ["fin.report.vat", data.vat_halalas],
    ["fin.report.refunds", data.refunds_halalas],
    ["fin.report.expenses", data.expenses_halalas],
  ];
  return (
    <div className="space-y-3" data-testid="finance-summary-only">
      <p className="text-sm text-[var(--muted)]">{t("grp.finance.restricted")}</p>
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {rows.map(([label, value]) => (
          <Card key={label}>
            <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{t(label)}</p>
            <p className="font-display mt-1 text-2xl tabular-nums">{formatSar(value ?? 0)}</p>
          </Card>
        ))}
      </div>
      <Card className="border-2 border-[var(--gold)] bg-[#fff6dc]">
        <p className="text-sm font-semibold">{t("fin.report.estimate")}</p>
        <p className="font-display text-3xl tabular-nums">{formatSar(data.preliminary_operational_estimate_halalas ?? 0)}</p>
        <p className="mt-1 text-xs text-[var(--muted)]">{t("fin.report.estimateNote")}</p>
      </Card>
    </div>
  );
}

function Consolidated({ data }: { data: ConsolidatedReport }) {
  const { t, locale } = useI18n();
  const { access } = useAccess();
  const nameOf = (id: string, fallback: string | undefined) =>
    businessName(access.businesses.find((b) => b.id === id) ?? { name: fallback ?? "" }, locale);
  return (
    <Card data-testid="finance-consolidated">
      <div className="overflow-x-auto">
        <table className="w-full min-w-[560px] text-sm">
          <thead>
            <tr className="border-b border-[var(--line)] text-start text-xs uppercase tracking-wider text-[var(--muted)]">
              <th className="py-2 text-start">{t("grp.finance.business")}</th>
              <th className="py-2 text-end">{t("fin.report.netExVat")}</th>
              <th className="py-2 text-end">{t("fin.report.expenses")}</th>
              <th className="py-2 text-end">{t("fin.report.estimate")}</th>
            </tr>
          </thead>
          <tbody>
            {data.businesses.map((b) => (
              <tr key={b.business_id} className="border-b border-[var(--line)]">
                <td className="py-2">{nameOf(b.business_id, b.name)}</td>
                {b.status === "available" ? (
                  <>
                    <td className="py-2 text-end tabular-nums">{formatSar(b.net_sales_ex_vat_halalas ?? 0)}</td>
                    <td className="py-2 text-end tabular-nums">{formatSar(b.expenses_halalas ?? 0)}</td>
                    <td className="py-2 text-end tabular-nums">{formatSar(b.preliminary_operational_estimate_halalas ?? 0)}</td>
                  </>
                ) : (
                  <td colSpan={3} className="py-2 text-end text-[var(--muted)]">
                    {t("grp.finance.noOperationsShort")}
                  </td>
                )}
              </tr>
            ))}
          </tbody>
          <tfoot>
            <tr className="font-bold">
              <td className="py-2">{t("grp.finance.total")}</td>
              <td className="py-2 text-end tabular-nums">{formatSar(data.total_net_sales_ex_vat_halalas)}</td>
              <td className="py-2 text-end tabular-nums">{formatSar(data.total_expenses_halalas)}</td>
              <td className="py-2 text-end tabular-nums">{formatSar(data.total_preliminary_estimate_halalas)}</td>
            </tr>
          </tfoot>
        </table>
      </div>
      <p className="mt-3 text-xs text-[var(--muted)]">{t("grp.finance.consolidatedNote")} {t("led.combined.note")}</p>
    </Card>
  );
}
