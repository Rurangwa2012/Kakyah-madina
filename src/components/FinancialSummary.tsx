"use client";

import { useEffect, useState } from "react";
import { Card } from "@/components/ui";
import { listenQuery } from "@/lib/listen";
import { getFinancialReport, type FinancialReport } from "@/services/finance";
import { formatSar } from "@/utils/money";
import { useI18n } from "@/i18n/I18nProvider";

/** Loads restaurant_financial_report for a date range and refreshes when payments change. */
export function useFinancialReport(from: string, to: string): FinancialReport | null {
  const [report, setReport] = useState<FinancialReport | null>(null);
  useEffect(
    () =>
      listenQuery(
        "payments",
        async () => [await getFinancialReport(from, to)],
        (rows) => setReport(rows[0] ?? null),
      ),
    [from, to],
  );
  return report;
}

function Stat({ label, value, hint }: { label: string; value: string; hint?: string }) {
  return (
    <Card>
      <p className="text-sm text-[var(--muted)]">{label}</p>
      <p className="font-display text-2xl">{value}</p>
      {hint ? <p className="mt-1 text-xs text-[var(--muted)]">{hint}</p> : null}
    </Card>
  );
}

/** Sales, VAT, refunds, payments, expenses and balances for the owner, from source records. */
export function FinancialSummary({ report }: { report: FinancialReport | null }) {
  const { t } = useI18n();
  if (!report) return <p className="text-sm text-[var(--muted)]">{t("loading")}</p>;
  const methods = Object.entries(report.payments_received).sort((a, b) => b[1] - a[1]);
  const paidOut = Object.entries(report.refunds_paid_out);
  return (
    <div className="space-y-3" data-testid="financial-summary">
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Stat label={t("fin.report.grossSales")} value={formatSar(report.pos_sales.gross_halalas)} />
        <Stat label={t("fin.report.discounts")} value={formatSar(report.pos_sales.discounts_halalas)} />
        <Stat label={t("fin.report.netSales")} value={formatSar(report.pos_sales.net_inc_vat_halalas)} />
        <Stat label={t("fin.report.vat")} value={formatSar(report.pos_sales.vat_halalas + report.group_orders.vat_halalas - report.refunds.vat_halalas)} />
        <Stat label={t("fin.report.groupRevenue")} value={formatSar(report.group_orders.revenue_inc_vat_halalas)} />
        <Stat label={t("fin.report.refunds")} value={formatSar(report.refunds.approved_halalas)} />
        <Stat label={t("fin.report.depositReturns")} value={formatSar(report.refunds.deposit_returns_halalas)} />
        <Stat
          label={t("fin.report.pendingRefunds")}
          value={`${report.refunds.pending_count} · ${formatSar(report.refunds.pending_halalas)}`}
        />
        <Stat label={t("fin.report.cash")} value={formatSar(report.cash_received_halalas)} />
        <Stat label={t("fin.report.electronic")} value={formatSar(report.electronic_received_halalas)} />
        <Stat label={t("fin.report.expenses")} value={formatSar(report.expenses.total_halalas)} />
        <Stat label={t("fin.report.purchases")} value={formatSar(report.purchases.total_halalas)} />
        <Stat label={t("fin.report.outstanding")} value={formatSar(report.outstanding.group_balance_due_halalas)} />
        <Stat label={t("fin.report.deposits")} value={formatSar(report.outstanding.customer_deposits_held_halalas)} />
        <Stat label={t("fin.report.supplierBalance")} value={formatSar(report.outstanding.supplier_balance_halalas)} />
        <Stat label={t("fin.report.netExVat")} value={formatSar(report.net_sales_ex_vat_halalas)} />
      </div>
      <Card className="border-[var(--gold)]">
        <p className="text-sm font-semibold">{t("fin.report.estimate")}</p>
        <p className="font-display text-3xl" data-testid="preliminary-estimate">
          {formatSar(report.preliminary_operational_estimate_halalas)}
        </p>
        <p className="mt-1 text-xs text-[var(--muted)]">{t("fin.report.estimateNote")}</p>
      </Card>
      <div className="grid gap-3 md:grid-cols-2">
        <Card>
          <h3 className="font-display text-xl">{t("fin.report.byMethod")}</h3>
          {methods.length === 0 ? <p className="text-sm text-[var(--muted)]">—</p> : null}
          {methods.map(([method, amount]) => (
            <p key={method} className="flex justify-between text-sm">
              <span>{t(method)}</span>
              <span>{formatSar(amount)}</span>
            </p>
          ))}
        </Card>
        <Card>
          <h3 className="font-display text-xl">{t("fin.report.refundsPaid")}</h3>
          {paidOut.length === 0 ? <p className="text-sm text-[var(--muted)]">—</p> : null}
          {paidOut.map(([method, amount]) => (
            <p key={method} className="flex justify-between text-sm">
              <span>{t(method)}</span>
              <span>{formatSar(amount)}</span>
            </p>
          ))}
        </Card>
      </div>
    </div>
  );
}
