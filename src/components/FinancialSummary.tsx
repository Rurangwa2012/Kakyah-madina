"use client";

import { useEffect, useState } from "react";
import { Card } from "@/components/ui";
import { FigureStatus } from "@/components/FigureStatus";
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

function Row({ label, value, strong }: { label: string; value: string; strong?: boolean }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-[var(--line)] py-2 last:border-b-0">
      <dt className="text-sm text-[var(--muted)]">{label}</dt>
      <dd className={strong ? "font-display text-xl tabular-nums" : "text-sm font-semibold tabular-nums"}>{value}</dd>
    </div>
  );
}

function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <Card>
      <h3 className="mb-1 text-xs font-bold uppercase tracking-wider text-[var(--muted)]">{title}</h3>
      <dl>{children}</dl>
    </Card>
  );
}

function Headline({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-2xl bg-[var(--panel)] p-4 ring-1 ring-[var(--line)]">
      <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{label}</p>
      <p className="font-display mt-1 text-2xl tabular-nums">{value}</p>
    </div>
  );
}

/** Sales, VAT, refunds, payments, expenses and balances, grouped so each figure has room. */
export function FinancialSummary({ report }: { report: FinancialReport | null }) {
  const { t } = useI18n();
  if (!report) return <p className="text-sm text-[var(--muted)]">{t("loading")}</p>;
  const methods = Object.entries(report.payments_received).sort((a, b) => b[1] - a[1]);
  const paidOut = Object.entries(report.refunds_paid_out);
  const vat = report.pos_sales.vat_halalas + report.group_orders.vat_halalas - report.refunds.vat_halalas;
  return (
    <div className="space-y-4" data-testid="financial-summary">
      <div className="flex flex-wrap items-center gap-2">
        <FigureStatus />
        <span className="text-xs text-[var(--muted)]">{t("grp.status.preliminaryHint")}</span>
      </div>
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Headline label={t("fin.report.netExVat")} value={formatSar(report.net_sales_ex_vat_halalas)} />
        <Headline label={t("fin.report.vat")} value={formatSar(vat)} />
        <Headline label={t("fin.report.cash")} value={formatSar(report.cash_received_halalas)} />
        <Headline label={t("fin.report.electronic")} value={formatSar(report.electronic_received_halalas)} />
      </div>
      <div className="grid gap-4 lg:grid-cols-2 2xl:grid-cols-3">
        <Section title={t("grp.report.sales")}>
          <Row label={t("fin.report.grossSales")} value={formatSar(report.pos_sales.gross_halalas)} />
          <Row label={t("fin.report.discounts")} value={formatSar(report.pos_sales.discounts_halalas)} />
          <Row label={t("fin.report.netSales")} value={formatSar(report.pos_sales.net_inc_vat_halalas)} />
          <Row label={t("fin.report.groupRevenue")} value={formatSar(report.group_orders.revenue_inc_vat_halalas)} />
          <Row label={t("grp.report.orders")} value={String(report.pos_sales.orders)} />
        </Section>
        <Section title={t("fin.report.byMethod")}>
          {methods.length === 0 ? <Row label="—" value={formatSar(0)} /> : null}
          {methods.map(([method, amount]) => (
            <Row key={method} label={t(method)} value={formatSar(amount)} />
          ))}
        </Section>
        <Section title={t("grp.report.refunds")}>
          <Row label={t("fin.report.refunds")} value={formatSar(report.refunds.approved_halalas)} />
          <Row label={t("fin.report.depositReturns")} value={formatSar(report.refunds.deposit_returns_halalas)} />
          <Row
            label={t("fin.report.pendingRefunds")}
            value={`${report.refunds.pending_count} · ${formatSar(report.refunds.pending_halalas)}`}
          />
          {paidOut.map(([method, amount]) => (
            <Row key={method} label={`${t("fin.report.refundsPaid")} · ${t(method)}`} value={formatSar(amount)} />
          ))}
        </Section>
        <Section title={t("grp.report.costs")}>
          <Row label={t("fin.report.expenses")} value={formatSar(report.expenses.total_halalas)} />
          <Row label={t("fin.report.purchases")} value={formatSar(report.purchases.total_halalas)} />
        </Section>
        <Section title={t("grp.report.balances")}>
          <Row label={t("fin.report.outstanding")} value={formatSar(report.outstanding.group_balance_due_halalas)} />
          <Row label={t("fin.report.deposits")} value={formatSar(report.outstanding.customer_deposits_held_halalas)} />
          <Row label={t("fin.report.supplierBalance")} value={formatSar(report.outstanding.supplier_balance_halalas)} />
        </Section>
        <Card className="border-2 border-[var(--gold)] bg-[#fff6dc]">
          <p className="text-sm font-semibold">{t("fin.report.estimate")}</p>
          <p className="font-display mt-1 text-3xl tabular-nums" data-testid="preliminary-estimate">
            {formatSar(report.preliminary_operational_estimate_halalas)}
          </p>
          <p className="mt-2 text-xs text-[var(--muted)]">{t("fin.report.estimateNote")}</p>
        </Card>
      </div>
    </div>
  );
}
