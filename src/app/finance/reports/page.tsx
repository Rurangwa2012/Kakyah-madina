"use client";

import { useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import {
  Amount,
  DataTable,
  DateField,
  ErrorText,
  ExportBar,
  FinanceSection,
  ReportStatus,
  ScopeFilters,
  accountName,
  errorMessage,
  monthStart,
  todayKey,
  useLedgerScope,
  type LedgerScopeState,
} from "@/components/finance/ledgerUi";
import { useI18n } from "@/i18n/I18nProvider";
import {
  csvAmount,
  getBalanceSheet,
  getCashFlow,
  getInventoryValuation,
  getProfitAndLoss,
  getSubledger,
  getTrialBalance,
  getVatWorking,
  proposeCogs,
  type BalanceSheet,
  type CashFlow,
  type InventoryValuation,
  type ProfitAndLoss,
  type Subledger,
  type SubledgerKind,
  type TrialBalance,
  type VatWorking,
} from "@/services/ledger";
import { cn } from "@/utils/format";

const TABS = ["tb", "pnl", "bs", "cf", "receivables", "payables", "advances", "security_deposits", "vat", "inventory"] as const;
type Tab = (typeof TABS)[number];

export default function ReportsPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.reports"]} title={t("led.reports.title")} subtitle={t("led.reports.subtitle")}>
      <Reports />
    </FinanceSection>
  );
}

function Reports() {
  const { t } = useI18n();
  const scope = useLedgerScope();
  const [tab, setTab] = useState<Tab>("pnl");
  const [from, setFrom] = useState(monthStart());
  const [to, setTo] = useState(todayKey());
  const pointInTime = tab === "bs" || tab === "receivables" || tab === "payables" || tab === "advances" || tab === "security_deposits";
  return (
    <div className="space-y-4">
      <div role="tablist" aria-label={t("led.reports.title")} className="no-print flex flex-wrap gap-1">
        {TABS.map((key) => (
          <button
            key={key}
            role="tab"
            type="button"
            aria-selected={tab === key}
            onClick={() => setTab(key)}
            className={cn(
              "min-h-10 rounded-xl px-3 text-sm font-semibold",
              tab === key ? "bg-[var(--spice)] text-white" : "bg-white ring-1 ring-[var(--line)]",
            )}
          >
            {t(`led.reports.tab.${key}`)}
          </button>
        ))}
      </div>
      <ScopeFilters scope={scope} withBranch={tab !== "vat" && tab !== "inventory"} requireBusiness={tab === "inventory"}>
        {tab === "inventory" ? (
          <DateField id="rep-month" label={t("led.reports.month")} value={from} onChange={(v) => setFrom(v ? `${v.slice(0, 7)}-01` : v)} />
        ) : pointInTime ? (
          <DateField id="rep-asof" label={t("led.scope.asOf")} value={to} onChange={setTo} />
        ) : (
          <>
            <DateField id="rep-from" label={t("led.scope.from")} value={from} onChange={setFrom} />
            <DateField id="rep-to" label={t("led.scope.to")} value={to} onChange={setTo} />
          </>
        )}
      </ScopeFilters>
      {scope.entity ? <ReportBody tab={tab} scope={scope} from={from} to={to} /> : null}
    </div>
  );
}

type AnyReport = TrialBalance | ProfitAndLoss | BalanceSheet | CashFlow | Subledger | VatWorking | InventoryValuation;

function ReportBody({ tab, scope, from, to }: { tab: Tab; scope: LedgerScopeState; from: string; to: string }) {
  const [data, setData] = useState<AnyReport | null>(null);
  const [error, setError] = useState("");
  const [tick, setTick] = useState(0);
  const entity = scope.entity?.id ?? "";
  const business = scope.business?.id ?? null;
  const branch = scope.branchId || null;
  useEffect(() => {
    setData(null);
    setError("");
    const s = { entity, business, branch };
    const load: Promise<AnyReport> | null =
      tab === "tb"
        ? getTrialBalance(s, from, to)
        : tab === "pnl"
          ? getProfitAndLoss(s, from, to)
          : tab === "bs"
            ? getBalanceSheet(s, to)
            : tab === "cf"
              ? getCashFlow(s, from, to)
              : tab === "vat"
                ? getVatWorking(entity, from, to)
                : tab === "inventory"
                  ? business
                    ? getInventoryValuation(business, from)
                    : null
                  : getSubledger(s, tab as SubledgerKind, to);
    load?.then(setData).catch((err) => setError(errorMessage(err)));
  }, [tab, entity, business, branch, from, to, tick]);
  const params = { from, to, branch };
  if (error) return <ErrorText error={error} />;
  if (!data) return null;
  const common = { entity, business, params };
  switch (tab) {
    case "tb":
      return <TrialBalanceView data={data as TrialBalance} {...common} />;
    case "pnl":
      return <PnlView data={data as ProfitAndLoss} {...common} />;
    case "bs":
      return <BalanceSheetView data={data as BalanceSheet} {...common} />;
    case "cf":
      return <CashFlowView data={data as CashFlow} {...common} />;
    case "vat":
      return <VatView data={data as VatWorking} {...common} />;
    case "inventory":
      return <InventoryView data={data as InventoryValuation} {...common} onProposed={() => setTick((n) => n + 1)} />;
    default:
      return <SubledgerView data={data as Subledger} {...common} />;
  }
}

interface ViewProps<T> {
  data: T;
  entity: string;
  business: string | null;
  params: Record<string, unknown>;
}

function Header({ title, status, partial, exportBar }: { title: string; status: "preliminary" | "reconciled"; partial?: boolean; exportBar: React.ReactNode }) {
  return (
    <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
      <div>
        <h3 className="font-display text-xl">{title}</h3>
        <ReportStatus status={status} partial={partial} />
      </div>
      {exportBar}
    </div>
  );
}

function TrialBalanceView({ data, entity, business, params }: ViewProps<TrialBalance>) {
  const { t, locale } = useI18n();
  return (
    <Card data-testid="report-tb">
      <Header
        title={t("led.reports.tab.tb")}
        status={data.status}
        partial={data.partial}
        exportBar={
          <ExportBar
            report="trial_balance"
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["code", "account", "opening", "debit", "credit", "closing"],
              rows: data.rows.map((r) => [r.code, accountName(r, locale), csvAmount(r.opening), csvAmount(r.debit), csvAmount(r.credit), csvAmount(r.closing)]),
            })}
          />
        }
      />
      <DataTable head={[{ label: t("led.col.account") }, { label: t("led.col.opening"), end: true }, { label: t("led.col.debit"), end: true }, { label: t("led.col.credit"), end: true }, { label: t("led.col.closing"), end: true }]}>
        {data.rows.map((r) => (
          <tr key={r.account_id} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">
              <span dir="ltr">{r.code}</span> {accountName(r, locale)}
            </td>
            <td className="py-2 pe-3 text-end"><Amount value={r.opening} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.debit} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.credit} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.closing} /></td>
          </tr>
        ))}
        <tr className="font-bold">
          <td className="py-2">{t("led.total")}</td>
          <td />
          <td className="py-2 pe-3 text-end" data-testid="tb-total-debit"><Amount value={data.total_debit} /></td>
          <td className="py-2 pe-3 text-end" data-testid="tb-total-credit"><Amount value={data.total_credit} /></td>
          <td />
        </tr>
      </DataTable>
      <p className={`mt-2 text-sm font-semibold ${data.total_debit === data.total_credit ? "text-emerald-800" : "text-red-700"}`}>
        {data.total_debit === data.total_credit ? t("led.reports.tbBalanced") : t("led.reports.tbUnbalanced")}
      </p>
    </Card>
  );
}

function PnlView({ data, entity, business, params }: ViewProps<ProfitAndLoss>) {
  const { t, locale } = useI18n();
  const groups: Array<[string, (r: ProfitAndLoss["rows"][number]) => boolean]> = [
    ["led.pnl.revenue", (r) => r.class === "revenue" && r.subclass !== "other_income"],
    ["led.pnl.costOfSales", (r) => r.class === "expense" && r.subclass === "cost_of_sales"],
    ["led.pnl.operatingExpenses", (r) => r.class === "expense" && r.subclass !== "cost_of_sales"],
    ["led.pnl.otherIncome", (r) => r.class === "revenue" && r.subclass === "other_income"],
  ];
  const s = data.summary;
  return (
    <Card data-testid="report-pnl">
      <Header
        title={t("led.reports.tab.pnl")}
        status={data.status}
        partial={data.partial}
        exportBar={
          <ExportBar
            report="profit_and_loss"
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["code", "account", "class", "amount"],
              rows: [
                ...data.rows.map((r) => [r.code, accountName(r, locale), r.subclass, csvAmount(r.amount)]),
                ["", "net_result", "", csvAmount(s.net_result)],
              ],
            })}
          />
        }
      />
      {groups.map(([title, match]) => {
        const rows = data.rows.filter(match);
        if (rows.length === 0) return null;
        return (
          <div key={title} className="mb-3">
            <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{t(title)}</p>
            <ul className="mt-1 divide-y divide-[var(--line)] text-sm">
              {rows.map((r) => (
                <li key={r.account_id} className="flex justify-between gap-2 py-1.5">
                  <span>
                    <span dir="ltr">{r.code}</span> {accountName(r, locale)}
                  </span>
                  <Amount value={r.amount} />
                </li>
              ))}
            </ul>
          </div>
        );
      })}
      <dl className="mt-2 space-y-1 border-t-2 border-[var(--ink)] pt-2 text-sm">
        {(
          [
            ["led.pnl.revenue", s.revenue],
            ["led.pnl.returns", s.returns],
            ["led.pnl.netRevenue", s.net_revenue],
            ["led.pnl.costOfSales", s.cost_of_sales],
            ["led.pnl.grossProfit", s.gross_profit],
            ["led.pnl.operatingExpenses", s.operating_expenses],
            ["led.pnl.otherIncome", s.other_income],
          ] as Array<[string, number]>
        ).map(([k, v]) => (
          <div key={k} className="flex justify-between">
            <dt>{t(k)}</dt>
            <dd><Amount value={v} /></dd>
          </div>
        ))}
        <div className="flex justify-between text-lg font-bold" data-testid="pnl-net-result">
          <dt>{data.status === "reconciled" ? t("led.pnl.accountingProfit") : t("led.pnl.netResult")}</dt>
          <dd><Amount value={s.net_result} strong /></dd>
        </div>
      </dl>
    </Card>
  );
}

function BalanceSheetView({ data, entity, business, params }: ViewProps<BalanceSheet>) {
  const { t, locale } = useI18n();
  const section = (title: string, cls: string, total: number, extra?: React.ReactNode) => (
    <div className="mb-3">
      <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{t(title)}</p>
      <ul className="mt-1 divide-y divide-[var(--line)] text-sm">
        {data.rows
          .filter((r) => r.class === cls)
          .map((r) => (
            <li key={r.account_id} className="flex justify-between gap-2 py-1.5">
              <span>
                <span dir="ltr">{r.code}</span> {accountName(r, locale)}
              </span>
              <Amount value={r.amount} />
            </li>
          ))}
        {extra}
        <li className="flex justify-between py-1.5 font-bold">
          <span>{t("led.total")}</span>
          <Amount value={total} />
        </li>
      </ul>
    </div>
  );
  return (
    <Card data-testid="report-bs">
      <Header
        title={t("led.reports.tab.bs")}
        status={data.status}
        partial={data.partial}
        exportBar={
          <ExportBar
            report="balance_sheet"
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["code", "account", "class", "amount"],
              rows: [...data.rows.map((r) => [r.code, accountName(r, locale), r.class, csvAmount(r.amount)]), ["", "current_result", "equity", csvAmount(data.current_result)]],
            })}
          />
        }
      />
      <div className="grid gap-4 lg:grid-cols-2">
        <div>{section("led.bs.assets", "asset", data.total_assets)}</div>
        <div>
          {section("led.bs.liabilities", "liability", data.total_liabilities)}
          {section(
            "led.bs.equity",
            "equity",
            data.total_equity + data.current_result,
            <li className="flex justify-between gap-2 py-1.5">
              <span>{t("led.bs.currentResult")}</span>
              <Amount value={data.current_result} />
            </li>,
          )}
        </div>
      </div>
      <p className={`mt-2 text-sm font-semibold ${data.balanced ? "text-emerald-800" : "text-red-700"}`} data-testid="bs-balanced">
        {data.balanced ? t("led.bs.balanced") : t("led.bs.unbalanced")}
      </p>
    </Card>
  );
}

function CashFlowView({ data, entity, business, params }: ViewProps<CashFlow>) {
  const { t, locale } = useI18n();
  const sections = ["operating", "investing", "financing"];
  return (
    <Card data-testid="report-cf">
      <Header
        title={t("led.reports.tab.cf")}
        status={data.status}
        partial={data.partial}
        exportBar={
          <ExportBar
            report="cash_flow"
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["section", "code", "account", "inflow", "outflow"],
              rows: data.rows.map((r) => [r.section, r.code, accountName(r, locale), csvAmount(r.inflow), csvAmount(r.outflow)]),
            })}
          />
        }
      />
      <p className="mb-2 text-xs text-[var(--muted)]">{t("led.cf.method")}</p>
      {sections.map((sec) => {
        const rows = data.rows.filter((r) => r.section === sec);
        if (rows.length === 0) return null;
        const net = rows.reduce((s, r) => s + r.inflow - r.outflow, 0);
        return (
          <div key={sec} className="mb-3">
            <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{t(`led.cf.${sec}`)}</p>
            <ul className="mt-1 divide-y divide-[var(--line)] text-sm">
              {rows.map((r) => (
                <li key={r.code} className="flex justify-between gap-2 py-1.5">
                  <span>
                    <span dir="ltr">{r.code}</span> {accountName(r, locale)}
                  </span>
                  <Amount value={r.inflow - r.outflow} />
                </li>
              ))}
              <li className="flex justify-between py-1.5 font-bold">
                <span>{t("led.total")}</span>
                <Amount value={net} />
              </li>
            </ul>
          </div>
        );
      })}
      <dl className="space-y-1 border-t-2 border-[var(--ink)] pt-2 text-sm">
        {(
          [
            ["led.cf.opening", data.opening_cash],
            ["led.cf.netChange", data.net_change],
            ["led.cf.closing", data.closing_cash],
            ["led.cf.transfers", data.internal_transfers],
          ] as Array<[string, number]>
        ).map(([k, v]) => (
          <div key={k} className="flex justify-between">
            <dt>{t(k)}</dt>
            <dd><Amount value={v} /></dd>
          </div>
        ))}
      </dl>
    </Card>
  );
}

function SubledgerView({ data, entity, business, params }: ViewProps<Subledger>) {
  const { t } = useI18n();
  const total = data.rows.reduce((s, r) => s + r.balance, 0);
  return (
    <Card data-testid={`report-${data.kind}`}>
      <Header
        title={t(`led.reports.tab.${data.kind}`)}
        status={data.status}
        exportBar={
          <ExportBar
            report={data.kind}
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["reference", "since", "balance", "0-30", "31-60", "61-90", "90+"],
              rows: data.rows.map((r) => [r.label, r.first_date, csvAmount(r.balance), csvAmount(r.d0_30), csvAmount(r.d31_60), csvAmount(r.d61_90), csvAmount(r.d90_plus)]),
            })}
          />
        }
      />
      <DataTable
        head={[
          { label: t("led.col.reference") },
          { label: t("led.col.since") },
          { label: t("led.col.balance"), end: true },
          { label: t("led.age.d0_30"), end: true },
          { label: t("led.age.d31_60"), end: true },
          { label: t("led.age.d61_90"), end: true },
          { label: t("led.age.d90_plus"), end: true },
        ]}
      >
        {data.rows.map((r) => (
          <tr key={r.subledger_id} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">{r.label}</td>
            <td className="py-2 pe-3">{r.first_date}</td>
            <td className="py-2 pe-3 text-end"><Amount value={r.balance} strong /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.d0_30} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.d31_60} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.d61_90} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.d90_plus} /></td>
          </tr>
        ))}
        <tr className="font-bold">
          <td className="py-2">{t("led.total")}</td>
          <td />
          <td className="py-2 pe-3 text-end"><Amount value={total} /></td>
          <td colSpan={4} />
        </tr>
      </DataTable>
      {data.rows.length === 0 ? <p className="py-4 text-sm text-[var(--muted)]">{t("led.empty")}</p> : null}
    </Card>
  );
}

function VatView({ data, entity, business, params }: ViewProps<VatWorking>) {
  const { t } = useI18n();
  return (
    <Card data-testid="report-vat">
      <Header
        title={t("led.reports.tab.vat")}
        status={data.status}
        exportBar={
          <ExportBar
            report="vat_working"
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["side", "tax_code", "base", "vat", "lines"],
              rows: data.rows.map((r) => [r.side, r.tax_code, csvAmount(r.base), csvAmount(r.vat), r.lines]),
            })}
          />
        }
      />
      <p className="mb-3 rounded-xl bg-amber-50 px-3 py-2 text-sm text-amber-900">{t("led.vat.notReturn")}</p>
      <p className="mb-2 text-sm">
        {data.legal_entity} · {t(`led.vatStatus.${data.vat_status}`)} · {data.vat_number ?? t("led.vat.noNumber")}
      </p>
      <DataTable head={[{ label: t("led.vat.side") }, { label: t("led.vat.code") }, { label: t("led.vat.base"), end: true }, { label: t("led.vat.vat"), end: true }]}>
        {data.rows.map((r) => (
          <tr key={`${r.side}-${r.tax_code}`} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">{t(`led.vat.${r.side}`)}</td>
            <td className="py-2 pe-3">{t(`led.tax.${r.tax_code}`)}</td>
            <td className="py-2 pe-3 text-end"><Amount value={r.base} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={r.vat} /></td>
          </tr>
        ))}
      </DataTable>
      <dl className="mt-3 space-y-1 text-sm">
        <div className="flex justify-between"><dt>{t("led.vat.outputTotal")}</dt><dd><Amount value={data.output_vat} /></dd></div>
        <div className="flex justify-between"><dt>{t("led.vat.inputTotal")}</dt><dd><Amount value={data.input_vat} /></dd></div>
        <div className="flex justify-between font-bold"><dt>{t("led.vat.net")}</dt><dd><Amount value={data.output_vat - data.input_vat} /></dd></div>
      </dl>
    </Card>
  );
}

function InventoryView({ data, entity, business, params, onProposed }: ViewProps<InventoryValuation> & { onProposed: () => void }) {
  const { t } = useI18n();
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const propose = async () => {
    try {
      await proposeCogs(data.business_id, data.period_start);
      setMessage(t("led.inventory.proposed"));
      onProposed();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="report-inventory">
      <Header
        title={t("led.reports.tab.inventory")}
        status="preliminary"
        exportBar={
          <ExportBar
            report="inventory_valuation"
            entityId={entity}
            businessId={business}
            params={params}
            build={() => ({
              header: ["item", "unit", "opening_qty", "purchased_qty", "purchased_value", "closing_qty", "unit_cost", "closing_value", "warning"],
              rows: data.items.map((i) => [i.name, i.unit, i.opening_qty, i.purchased_qty, csvAmount(i.purchased_value), i.closing_qty, i.unit_cost === null ? "" : (i.unit_cost / 100).toFixed(4), csvAmount(i.closing_value), i.warning ?? ""]),
            })}
          />
        }
      />
      <p className="mb-2 text-xs text-[var(--muted)]">{t("led.inventory.method")}</p>
      <DataTable
        head={[
          { label: t("led.inventory.item") },
          { label: t("led.inventory.purchased"), end: true },
          { label: t("led.inventory.closingQty"), end: true },
          { label: t("led.inventory.unitCost"), end: true },
          { label: t("led.inventory.closingValue"), end: true },
        ]}
      >
        {data.items.map((i) => (
          <tr key={i.inventory_id} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">
              {i.name}
              {i.warning ? <span className="ms-2 rounded bg-amber-100 px-1.5 text-xs text-amber-900">{t("led.inventory.noCost")}</span> : null}
            </td>
            <td className="py-2 pe-3 text-end"><Amount value={i.purchased_value} /></td>
            <td className="py-2 pe-3 text-end tabular-nums">
              {i.closing_qty} {i.unit}
            </td>
            <td className="py-2 pe-3 text-end"><Amount value={i.unit_cost === null ? null : Math.round(i.unit_cost)} /></td>
            <td className="py-2 pe-3 text-end"><Amount value={i.closing_value} /></td>
          </tr>
        ))}
      </DataTable>
      <dl className="mt-3 space-y-1 text-sm">
        <div className="flex justify-between"><dt>{t("led.inventory.ledger")}</dt><dd><Amount value={data.ledger_inventory} /></dd></div>
        <div className="flex justify-between"><dt>{t("led.inventory.closing")}</dt><dd><Amount value={data.closing_value} /></dd></div>
        <div className="flex justify-between font-bold" data-testid="inventory-cogs"><dt>{t("led.inventory.cogs")}</dt><dd><Amount value={data.cogs} /></dd></div>
      </dl>
      {data.uncosted_items > 0 ? <p className="mt-2 text-sm text-amber-900">{t("led.inventory.uncosted", { count: data.uncosted_items })}</p> : null}
      <div className="no-print mt-3 flex items-center gap-3">
        <Button variant="ghost" disabled={data.cogs === 0} onClick={propose}>
          {t("led.inventory.propose")}
        </Button>
        {message ? <span className="text-sm text-emerald-800">{message}</span> : null}
      </div>
      <ErrorText error={error} />
    </Card>
  );
}
