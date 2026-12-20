"use client";

import { useEffect, useMemo, useState } from "react";
import { ProtectedPage } from "@/components/ProtectedPage";
import { Card, PageHeader } from "@/components/ui";
import { movementKey } from "@/utils/format";
import { FinancialSummary, useFinancialReport } from "@/components/FinancialSummary";
import { emptySummary, listenDailySummaries, listenExpenses } from "@/services/finance";
import { listenStockMovements } from "@/services/inventory";
import { listenRecentOrders } from "@/services/orders";
import { formatSar } from "@/utils/money";
import { rangeForFilter, toDateKey, type DateFilter } from "@/utils/date";
import { useI18n } from "@/i18n/I18nProvider";
import type { DailySummary, Expense, StockMovement, StudentOrder } from "@/types";

export default function ReportsPage() {
  return (
    <ProtectedPage allow={["owner"]} need="finance.reports">
      <Reports />
    </ProtectedPage>
  );
}

function Reports() {
  const { t } = useI18n();
  const [filter, setFilter] = useState<DateFilter>("month");
  const [customStart, setCustomStart] = useState(toDateKey());
  const [customEnd, setCustomEnd] = useState(toDateKey());
  const [summaries, setSummaries] = useState<DailySummary[]>([]);
  const [orders, setOrders] = useState<StudentOrder[]>([]);
  const [expenses, setExpenses] = useState<Expense[]>([]);
  const [movements, setMovements] = useState<StockMovement[]>([]);

  const range = rangeForFilter(filter, customStart, customEnd);
  const startKey = toDateKey(new Date(range.start));
  const endKey = toDateKey(new Date(range.end));

  const report = useFinancialReport(startKey, endKey);
  useEffect(() => listenDailySummaries(startKey, endKey, setSummaries), [startKey, endKey]);
  useEffect(() => listenRecentOrders(setOrders), []);
  useEffect(() => listenExpenses(setExpenses), []);
  useEffect(() => listenStockMovements(null, setMovements), []);

  const totals = useMemo(
    () =>
      summaries.reduce((acc, row) => {
        acc.total_sales_halalas += row.total_sales_halalas;
        acc.student_sales_halalas += row.student_sales_halalas;
        acc.group_sales_halalas += row.group_sales_halalas;
        acc.cash_sales_halalas += row.cash_sales_halalas;
        acc.card_sales_halalas += row.card_sales_halalas;
        acc.mobile_sales_halalas += row.mobile_sales_halalas;
        acc.mada_sales_halalas += row.mada_sales_halalas ?? 0;
        acc.apple_pay_sales_halalas += row.apple_pay_sales_halalas ?? 0;
        acc.refunds_halalas += row.refunds_halalas ?? 0;
        acc.discounts_halalas += row.discounts_halalas ?? 0;
        acc.expenses_halalas += row.expenses_halalas;
        acc.order_count += row.order_count;
        return acc;
      }, emptySummary()),
    [summaries],
  );

  const best = useMemo(() => {
    const map = new Map<string, number>();
    for (const order of orders) {
      if (order.created_at < range.start || order.created_at > range.end) continue;
      for (const line of order.lines) map.set(line.name, (map.get(line.name) ?? 0) + line.quantity);
    }
    return [...map.entries()].sort((a, b) => b[1] - a[1]).slice(0, 8);
  }, [orders, range]);

  return (
    <div>
      <PageHeader title={t("reports.title")} subtitle={t("reports.subtitle")} />
      <div className="mb-5 flex flex-wrap items-center gap-2">
        <div role="group" aria-label={t("grp.report.period")} className="inline-flex flex-wrap rounded-2xl bg-white p-1 ring-1 ring-[var(--line)]">
          {(["today", "yesterday", "week", "month", "custom"] as DateFilter[]).map((key) => (
            <button
              key={key}
              type="button"
              aria-pressed={filter === key}
              onClick={() => setFilter(key)}
              className={
                filter === key
                  ? "min-h-10 rounded-xl bg-[var(--spice)] px-4 text-sm font-bold text-white"
                  : "min-h-10 rounded-xl px-4 text-sm font-semibold text-[var(--ink)] hover:bg-[var(--paper)]"
              }
            >
              {t(key)}
            </button>
          ))}
        </div>
        {filter === "custom" ? (
          <div className="flex gap-2">
            <input className="w-auto" type="date" aria-label={t("grp.report.from")} value={customStart} onChange={(e) => setCustomStart(e.target.value)} />
            <input className="w-auto" type="date" aria-label={t("grp.report.to")} value={customEnd} onChange={(e) => setCustomEnd(e.target.value)} />
          </div>
        ) : null}
      </div>
      <FinancialSummary report={report} />
      <p className="mt-3 text-sm text-[var(--muted)]">
        {t("reports.studentSales")}: <span className="font-semibold text-[var(--ink)]">{formatSar(totals.student_sales_halalas)}</span>
        {" · "}
        {t("reports.orders")}: <span className="font-semibold text-[var(--ink)]">{totals.order_count}</span>
        {" · "}
        {t("reports.expenseCount")}:{" "}
        <span className="font-semibold text-[var(--ink)]">
          {expenses.filter((row) => row.date_key >= startKey && row.date_key <= endKey).length}
        </span>
      </p>
      <div className="mt-4 grid gap-4 lg:grid-cols-2">
        <Card>
          <h3 className="mb-2 text-xs font-bold uppercase tracking-wider text-[var(--muted)]">{t("reports.best")}</h3>
          {best.length === 0 ? <p className="text-sm text-[var(--muted)]">—</p> : null}
          <ol className="divide-y divide-[var(--line)] text-sm">
            {best.map(([name, qty]) => (
              <li key={name} className="flex justify-between gap-3 py-2">
                <span className="truncate">{name}</span>
                <span className="font-semibold tabular-nums">{qty}</span>
              </li>
            ))}
          </ol>
        </Card>
        <Card>
          <h3 className="mb-2 text-xs font-bold uppercase tracking-wider text-[var(--muted)]">{t("reports.stock")}</h3>
          {movements.length === 0 ? <p className="text-sm text-[var(--muted)]">—</p> : null}
          <ul className="divide-y divide-[var(--line)] text-sm">
            {movements.slice(0, 10).map((row) => (
              <li key={row.id} className="flex justify-between gap-3 py-2">
                <span className="truncate">{row.item_name}</span>
                <span className="shrink-0 text-[var(--muted)]">
                  {t(movementKey(row.type))} · <span className="font-semibold text-[var(--ink)] tabular-nums">{row.quantity}</span>
                </span>
              </li>
            ))}
          </ul>
        </Card>
      </div>
    </div>
  );
}
