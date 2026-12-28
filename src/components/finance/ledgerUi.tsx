"use client";

import { useCallback, useEffect, useState } from "react";
import { FigureStatus } from "@/components/FigureStatus";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Card, PageHeader } from "@/components/ui";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import type { Locale } from "@/i18n/messages";
import {
  downloadCsv,
  getMyEntities,
  logExport,
  toCsv,
  type FigureState,
  type LedgerBusiness,
  type LedgerEntity,
  type MyEntities,
  type NamedAccount,
} from "@/services/ledger";
import { businessName } from "@/utils/businessName";
import { cn } from "@/utils/format";
import { formatSar } from "@/utils/money";

/** Finance permission held in any business or group-wide (what the screens may offer). */
export function useFinancePermission(): (code: string) => boolean {
  const { access, canGroup } = useAccess();
  return useCallback(
    (code: string) => canGroup(code) || access.businesses.some((b) => b.permissions.includes(code)),
    [access.businesses, canGroup],
  );
}

/** Finance workspace page with a permission check: the database enforces the same rule on every call. */
export function FinanceSection({
  need,
  title,
  subtitle,
  actions,
  children,
}: {
  need: string[];
  title: string;
  subtitle?: string;
  actions?: React.ReactNode;
  children: React.ReactNode;
}) {
  const has = useFinancePermission();
  const { loading } = useAccess();
  const allowed = loading || need.length === 0 || need.some(has);
  return (
    <WorkspacePage workspace="finance" allowed={allowed}>
      <div className="space-y-5">
        <PageHeader title={title} subtitle={subtitle} actions={actions} />
        {children}
      </div>
    </WorkspacePage>
  );
}

export function accountName(a: NamedAccount, locale: Locale): string {
  const local = locale === "ar" ? a.name_ar : locale === "ms" ? a.name_ms : null;
  return local?.trim() || a.name;
}

export function Amount({ value, strong = false }: { value: number | null | undefined; strong?: boolean }) {
  if (value === null || value === undefined) return <span className="text-[var(--muted)]">—</span>;
  return <span className={cn("tabular-nums", strong && "font-bold", value < 0 && "text-red-700")} dir="ltr">{formatSar(value)}</span>;
}

export function ErrorText({ error }: { error: string }) {
  if (!error) return null;
  return (
    <p role="alert" className="rounded-xl bg-red-50 px-3 py-2 text-sm text-red-800">
      {error}
    </p>
  );
}

export function errorMessage(err: unknown): string {
  if (err instanceof Error) return err.message;
  if (err && typeof err === "object" && "message" in err) return String((err as { message: unknown }).message);
  return "Error";
}

/** Preliminary / reconciled marker plus a note when the caller sees only part of the entity. */
export function ReportStatus({ status, partial }: { status: FigureState; partial?: boolean }) {
  const { t } = useI18n();
  return (
    <div className="flex flex-wrap items-center gap-2" data-testid="report-status">
      <FigureStatus status={status} />
      {partial ? <span className="text-xs text-[var(--muted)]">{t("led.partial")}</span> : null}
    </div>
  );
}

export interface LedgerScopeState {
  data: MyEntities | null;
  error: string;
  entity: LedgerEntity | undefined;
  business: LedgerBusiness | undefined;
  branchId: string;
  setEntityId: (id: string) => void;
  setBusinessId: (id: string) => void;
  setBranchId: (id: string) => void;
  reload: () => void;
}

/** Legal entity → business → branch selection shared by the finance screens. */
export function useLedgerScope(): LedgerScopeState {
  const [data, setData] = useState<MyEntities | null>(null);
  const [error, setError] = useState("");
  const [entityId, setEntityId] = useState("");
  const [businessId, setBusinessId] = useState("");
  const [branchId, setBranchId] = useState("");
  const [tick, setTick] = useState(0);
  useEffect(() => {
    getMyEntities()
      .then((d) => {
        setData(d);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [tick]);
  const entity = data?.entities.find((e) => e.id === entityId) ?? data?.entities[0];
  const business = entity?.businesses.find((b) => b.id === businessId);
  return {
    data,
    error,
    entity,
    business,
    branchId: business?.branches.some((b) => b.id === branchId) ? branchId : "",
    setEntityId: (id) => {
      setEntityId(id);
      setBusinessId("");
      setBranchId("");
    },
    setBusinessId: (id) => {
      setBusinessId(id);
      setBranchId("");
    },
    setBranchId,
    reload: () => setTick((n) => n + 1),
  };
}

/** Entity, business and branch filters. `requireBusiness` hides the "all businesses" choice. */
export function ScopeFilters({
  scope,
  withBranch = true,
  requireBusiness = false,
  children,
}: {
  scope: LedgerScopeState;
  withBranch?: boolean;
  requireBusiness?: boolean;
  children?: React.ReactNode;
}) {
  const { t, locale } = useI18n();
  const { data, entity, business } = scope;
  useEffect(() => {
    if (requireBusiness && entity && !business && entity.businesses[0]) scope.setBusinessId(entity.businesses[0].id);
  }, [requireBusiness, entity, business, scope]);
  if (!data) return <p className="text-sm text-[var(--muted)]">{scope.error || t("loading")}</p>;
  if (data.entities.length === 0) return <NoLedger unlinked={data.unlinked.map((b) => businessName(b, locale))} />;
  return (
    <div className="no-print flex flex-wrap items-end gap-3" data-testid="scope-filters">
      <div className="min-w-56">
        <label htmlFor="led-entity">{t("led.scope.entity")}</label>
        <select id="led-entity" value={entity?.id ?? ""} onChange={(e) => scope.setEntityId(e.target.value)}>
          {data.entities.map((e) => (
            <option key={e.id} value={e.id}>
              {e.name}
            </option>
          ))}
        </select>
      </div>
      <div className="min-w-48">
        <label htmlFor="led-business">{t("led.scope.business")}</label>
        <select id="led-business" value={business?.id ?? ""} onChange={(e) => scope.setBusinessId(e.target.value)}>
          {requireBusiness ? null : <option value="">{t("led.scope.allBusinesses")}</option>}
          {entity?.businesses.map((b) => (
            <option key={b.id} value={b.id}>
              {businessName(b, locale)}
            </option>
          ))}
        </select>
      </div>
      {withBranch && business && business.branches.length > 1 ? (
        <div className="min-w-40">
          <label htmlFor="led-branch">{t("led.scope.branch")}</label>
          <select id="led-branch" value={scope.branchId} onChange={(e) => scope.setBranchId(e.target.value)}>
            <option value="">{t("led.scope.allBranches")}</option>
            {business.branches.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name}
              </option>
            ))}
          </select>
        </div>
      ) : null}
      {children}
    </div>
  );
}

export function NoLedger({ unlinked }: { unlinked: string[] }) {
  const { t } = useI18n();
  return (
    <Card data-testid="no-ledger" className="border-dashed">
      <p className="font-semibold">{t("led.noLedger.title")}</p>
      <p className="mt-1 text-sm text-[var(--muted)]">{t("led.noLedger.body")}</p>
      {unlinked.length > 0 ? <p className="mt-2 text-sm">{t("led.noLedger.unlinked", { names: unlinked.join(", ") })}</p> : null}
    </Card>
  );
}

export function DateField({ id, label, value, onChange }: { id: string; label: string; value: string; onChange: (v: string) => void }) {
  return (
    <div className="min-w-40">
      <label htmlFor={id}>{label}</label>
      <input id={id} type="date" value={value} onChange={(e) => onChange(e.target.value)} />
    </div>
  );
}

/** CSV download (logged in the activity log) and print. */
export function ExportBar({
  report,
  entityId,
  businessId,
  params,
  build,
}: {
  report: string;
  entityId: string;
  businessId: string | null;
  params: Record<string, unknown>;
  build: () => { header: string[]; rows: Array<Array<string | number | null | undefined>> } | null;
}) {
  const { t } = useI18n();
  const [error, setError] = useState("");
  const csv = async () => {
    const table = build();
    if (!table) return;
    try {
      await logExport(report, entityId, businessId, params);
      downloadCsv(`${report}-${String(params.to ?? params.as_of ?? params.from ?? "")}.csv`, toCsv(table.header, table.rows));
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const print = async () => {
    try {
      await logExport(`${report}:print`, entityId, businessId, params);
    } catch {
      // printing is still allowed; the attempt is logged where possible
    }
    window.print();
  };
  return (
    <div className="no-print flex flex-wrap items-center gap-2">
      <button type="button" onClick={csv} className="min-h-10 rounded-xl bg-white px-3 text-sm font-semibold ring-1 ring-[var(--line)]">
        {t("led.export.csv")}
      </button>
      <button type="button" onClick={print} className="min-h-10 rounded-xl bg-white px-3 text-sm font-semibold ring-1 ring-[var(--line)]">
        {t("led.export.print")}
      </button>
      {error ? <span className="text-xs text-red-700">{error}</span> : null}
    </div>
  );
}

export function monthStart(date = new Date()): string {
  const key = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit" }).format(date);
  return `${key}-01`;
}

export function todayKey(): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
}

/** A simple table; numbers align to the end. */
export function DataTable({ head, children, testId }: { head: Array<{ label: string; end?: boolean }>; children: React.ReactNode; testId?: string }) {
  return (
    <div className="overflow-x-auto" data-testid={testId}>
      <table className="w-full min-w-[560px] text-sm">
        <thead>
          <tr className="border-b border-[var(--line)] text-xs uppercase tracking-wider text-[var(--muted)]">
            {head.map((h, i) => (
              <th key={i} className={cn("py-2 pe-3", h.end ? "text-end" : "text-start")}>
                {h.label}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>{children}</tbody>
      </table>
    </div>
  );
}
