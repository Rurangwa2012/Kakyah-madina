"use client";

import { useEffect, useState } from "react";
import { Card } from "@/components/ui";
import { EntryDetailPanel } from "@/components/finance/EntryDetailPanel";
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
} from "@/components/finance/ledgerUi";
import { useI18n } from "@/i18n/I18nProvider";
import { csvAmount, getAccountLines, getTrialBalance, type AccountLines, type TrialBalance } from "@/services/ledger";

export default function LedgerPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.reports", "finance.journal.post"]} title={t("led.ledger.title")} subtitle={t("led.ledger.subtitle")}>
      <Ledger />
    </FinanceSection>
  );
}

function Ledger() {
  const { t, locale } = useI18n();
  const scope = useLedgerScope();
  const [from, setFrom] = useState(monthStart());
  const [to, setTo] = useState(todayKey());
  const [tb, setTb] = useState<TrialBalance | null>(null);
  const [account, setAccount] = useState<string | null>(null);
  const [lines, setLines] = useState<AccountLines | null>(null);
  const [entry, setEntry] = useState<string | null>(null);
  const [error, setError] = useState("");
  const entityId = scope.entity?.id;
  const businessId = scope.business?.id ?? null;
  const branchId = scope.branchId || null;

  useEffect(() => {
    setTb(null);
    setAccount(null);
    if (!entityId) return;
    getTrialBalance({ entity: entityId, business: businessId, branch: branchId }, from, to)
      .then((d) => {
        setTb(d);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [entityId, businessId, branchId, from, to]);

  useEffect(() => {
    setLines(null);
    if (!account) return;
    getAccountLines(account, from, to, { business: businessId, branch: branchId })
      .then(setLines)
      .catch((err) => setError(errorMessage(err)));
  }, [account, from, to, businessId, branchId]);

  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope}>
        <DateField id="led-from" label={t("led.scope.from")} value={from} onChange={setFrom} />
        <DateField id="led-to" label={t("led.scope.to")} value={to} onChange={setTo} />
      </ScopeFilters>
      <ErrorText error={error} />
      {tb && entityId ? (
        <Card data-testid="ledger-accounts">
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
            <ReportStatus status={tb.status} partial={tb.partial} />
            <ExportBar
              report="general_ledger_accounts"
              entityId={entityId}
              businessId={businessId}
              params={{ from, to, branch: branchId }}
              build={() => ({
                header: ["code", "account", "opening", "debit", "credit", "closing"],
                rows: tb.rows.map((r) => [r.code, accountName(r, locale), csvAmount(r.opening), csvAmount(r.debit), csvAmount(r.credit), csvAmount(r.closing)]),
              })}
            />
          </div>
          <p className="mb-2 text-xs text-[var(--muted)]">{t("led.ledger.clickHint")}</p>
          <DataTable
            head={[
              { label: t("led.col.account") },
              { label: t("led.col.opening"), end: true },
              { label: t("led.col.debit"), end: true },
              { label: t("led.col.credit"), end: true },
              { label: t("led.col.closing"), end: true },
            ]}
          >
            {tb.rows.map((r) => (
              <tr
                key={r.account_id}
                className={`cursor-pointer border-b border-[var(--line)] hover:bg-[var(--paper)] ${account === r.account_id ? "bg-[var(--paper)]" : ""}`}
                onClick={() => setAccount(r.account_id)}
              >
                <td className="py-2 pe-3">
                  <button type="button" className="text-start underline-offset-2 hover:underline">
                    <span dir="ltr">{r.code}</span> {accountName(r, locale)}
                  </button>
                </td>
                <td className="py-2 pe-3 text-end">
                  <Amount value={r.opening} />
                </td>
                <td className="py-2 pe-3 text-end">
                  <Amount value={r.debit} />
                </td>
                <td className="py-2 pe-3 text-end">
                  <Amount value={r.credit} />
                </td>
                <td className="py-2 pe-3 text-end">
                  <Amount value={r.closing} strong />
                </td>
              </tr>
            ))}
          </DataTable>
          {tb.rows.length === 0 ? <p className="py-4 text-sm text-[var(--muted)]">{t("led.empty")}</p> : null}
        </Card>
      ) : null}
      {lines ? (
        <Card data-testid="account-lines">
          <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
            <p className="font-semibold">
              <span dir="ltr">{lines.account.code}</span> {accountName(lines.account, locale)}
            </p>
            <p className="text-sm">
              {t("led.col.opening")}: <Amount value={lines.opening} />
            </p>
          </div>
          <DataTable
            head={[
              { label: t("led.col.date") },
              { label: t("led.col.entry") },
              { label: t("led.col.description") },
              { label: t("led.col.source") },
              { label: t("led.col.debit"), end: true },
              { label: t("led.col.credit"), end: true },
            ]}
          >
            {lines.lines.map((l, i) => (
              <tr key={`${l.entry_id}-${i}`} className="border-b border-[var(--line)]">
                <td className="py-2 pe-3 whitespace-nowrap">{l.entry_date}</td>
                <td className="py-2 pe-3">
                  <button type="button" className="font-mono text-xs underline" dir="ltr" onClick={() => setEntry(l.entry_id)}>
                    {l.entry_number}
                  </button>
                </td>
                <td className="py-2 pe-3">{[l.description, l.memo].filter(Boolean).join(" · ")}</td>
                <td className="py-2 pe-3">{l.source_label ?? l.subledger_label ?? ""}</td>
                <td className="py-2 pe-3 text-end">{l.debit ? <Amount value={l.debit} /> : null}</td>
                <td className="py-2 pe-3 text-end">{l.credit ? <Amount value={l.credit} /> : null}</td>
              </tr>
            ))}
          </DataTable>
          {lines.lines.length === 0 ? <p className="py-4 text-sm text-[var(--muted)]">{t("led.empty")}</p> : null}
        </Card>
      ) : null}
      {entry ? <EntryDetailPanel entryId={entry} onClose={() => setEntry(null)} onOpenEntry={setEntry} /> : null}
    </div>
  );
}
