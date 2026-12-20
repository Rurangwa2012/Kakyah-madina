"use client";

import { businessName } from "@/utils/businessName";
import { useEffect, useMemo, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { FinancialSummary } from "@/components/FinancialSummary";
import { PendingModule } from "@/components/PendingModule";
import { Card, PageHeader } from "@/components/ui";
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
  return (
    <WorkspacePage workspace="finance">
      <Finance />
    </WorkspacePage>
  );
}

type Scope = { kind: "business"; id: string; full: boolean } | { kind: "consolidated" };

/** Finance workspace foundation: existing reports per authorised business; the ledger is Phase 3. */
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
      list.push({ key: "consolidated", label: t("grp.finance.consolidated"), scope: { kind: "consolidated" } });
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
    <div className="space-y-5">
      <PageHeader title={t("grp.finance.title")} subtitle={t("grp.finance.subtitle")} />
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
      <PendingModule phase={3} items={["grp.finance.p1", "grp.finance.p2", "grp.finance.p3", "grp.finance.p4", "grp.finance.p5", "grp.finance.p6"]} />
    </div>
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
      <p className="mt-3 text-xs text-[var(--muted)]">{t("grp.finance.consolidatedNote")}</p>
    </Card>
  );
}
