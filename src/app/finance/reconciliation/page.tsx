"use client";

import { useCallback, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import {
  Amount,
  DataTable,
  DateField,
  ErrorText,
  FinanceSection,
  ScopeFilters,
  accountName,
  errorMessage,
  monthStart,
  todayKey,
  useLedgerScope,
} from "@/components/finance/ledgerUi";
import { useI18n } from "@/i18n/I18nProvider";
import {
  getClearingReport,
  getDailyCash,
  getStatementSuggestions,
  importStatement,
  listAccounts,
  listImports,
  listPeriods,
  listReconciliations,
  matchStatementLine,
  recordBankDeposit,
  type AccountingPeriod,
  type ClearingReport,
  type DailyCash,
  type LedgerAccount,
  type StatementSource,
  type StatementSuggestion,
  type ReconciliationRow,
} from "@/services/ledger";
import { EMPTY_MAPPING, mapRows, parseCsv, type ColumnMapping, type DateFormat, type Issue } from "@/utils/statementImport";
import { listUnsettledPayments, reconcileWithItems, type ReconciliationItemInput, type UnsettledPayment } from "@/services/ledgerSetup";
import { sarToHalalas } from "@/utils/money";

export default function ReconciliationPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.payment.reconcile"]} title={t("led.rec.title")} subtitle={t("led.rec.subtitle")}>
      <Reconciliation />
    </FinanceSection>
  );
}

function Reconciliation() {
  const scope = useLedgerScope();
  const [accounts, setAccounts] = useState<LedgerAccount[]>([]);
  const entity = scope.entity?.id;
  useEffect(() => {
    if (entity) listAccounts(entity).then(setAccounts).catch(() => setAccounts([]));
  }, [entity]);
  const reconcilable = accounts.filter((a) => a.reconcile && a.active);
  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} requireBusiness />
      {scope.business ? (
        <>
          <ClearingSection business={scope.business.id} />
          <DailyCashSection business={scope.business.id} />
        </>
      ) : null}
      {entity ? (
        <>
          <StatementSection entity={entity} accounts={reconcilable} />
          <AccountReconciliationSection entity={entity} accounts={reconcilable} />
        </>
      ) : null}
    </div>
  );
}

function ClearingSection({ business }: { business: string }) {
  const { t, locale } = useI18n();
  const [from, setFrom] = useState(monthStart());
  const [to, setTo] = useState(todayKey());
  const [data, setData] = useState<ClearingReport | null>(null);
  const [error, setError] = useState("");
  useEffect(() => {
    getClearingReport(business, from, to)
      .then((d) => {
        setData(d);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [business, from, to]);
  return (
    <Card data-testid="clearing-report">
      <h3 className="font-display text-lg">{t("led.rec.clearing")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.rec.clearingHint")}</p>
      <div className="no-print mt-2 flex flex-wrap gap-3">
        <DateField id="clr-from" label={t("led.scope.from")} value={from} onChange={setFrom} />
        <DateField id="clr-to" label={t("led.scope.to")} value={to} onChange={setTo} />
      </div>
      <ErrorText error={error} />
      {data ? (
        <>
          <DataTable
            head={[
              { label: t("led.col.date") },
              { label: t("led.rec.method") },
              { label: t("led.rec.system"), end: true },
              { label: t("led.rec.reported"), end: true },
              { label: t("led.rec.fees"), end: true },
              { label: t("led.rec.difference"), end: true },
              { label: t("led.col.status") },
            ]}
          >
            {data.days.map((d) => (
              <tr key={`${d.business_date}-${d.method}`} className="border-b border-[var(--line)]">
                <td className="py-2 pe-3">{d.business_date}</td>
                <td className="py-2 pe-3">{t(`led.method.${d.method}`)}</td>
                <td className="py-2 pe-3 text-end"><Amount value={d.system_taken - d.system_refunded} /></td>
                <td className="py-2 pe-3 text-end"><Amount value={d.reported_gross - d.reported_refunds} /></td>
                <td className="py-2 pe-3 text-end"><Amount value={d.fees} /></td>
                <td className="py-2 pe-3 text-end"><Amount value={d.difference} /></td>
                <td className="py-2 pe-3">
                  <span className={`rounded-full px-2 py-0.5 text-xs font-semibold ${d.status === "matched" ? "bg-emerald-50 text-emerald-800" : "bg-amber-50 text-amber-900"}`}>
                    {t(`led.rec.status.${d.status}`)}
                  </span>
                </td>
              </tr>
            ))}
          </DataTable>
          {data.days.length === 0 ? <p className="py-3 text-sm text-[var(--muted)]">{t("led.empty")}</p> : null}
          <p className="mt-3 text-sm font-semibold">{t("led.rec.clearingBalances")}</p>
          <ul className="mt-1 text-sm">
            {data.clearing_balances.map((c) => (
              <li key={c.code} className="flex justify-between gap-2">
                <span>
                  <span dir="ltr">{c.code}</span> {accountName(c, locale)}
                </span>
                <Amount value={c.balance} />
              </li>
            ))}
          </ul>
        </>
      ) : null}
    </Card>
  );
}

function DailyCashSection({ business }: { business: string }) {
  const { t } = useI18n();
  const [date, setDate] = useState(todayKey());
  const [data, setData] = useState<DailyCash | null>(null);
  const [amount, setAmount] = useState("");
  const [reference, setReference] = useState("");
  const [error, setError] = useState("");
  const load = useCallback(() => {
    getDailyCash(business, date)
      .then((d) => {
        setData(d);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [business, date]);
  useEffect(load, [load]);
  const deposit = async () => {
    try {
      await recordBankDeposit(business, date, sarToHalalas(Number(amount)), reference);
      setAmount("");
      setReference("");
      load();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="daily-cash">
      <h3 className="font-display text-lg">{t("led.rec.dailyCash")}</h3>
      <div className="no-print mt-2 flex flex-wrap gap-3">
        <DateField id="cash-date" label={t("led.col.date")} value={date} onChange={setDate} />
      </div>
      <ErrorText error={error} />
      {data ? (
        <>
          <DataTable
            head={[
              { label: t("led.rec.cashier") },
              { label: t("led.col.status") },
              { label: t("led.rec.opening"), end: true },
              { label: t("led.rec.expected"), end: true },
              { label: t("led.rec.counted"), end: true },
              { label: t("led.rec.difference"), end: true },
            ]}
          >
            {data.shifts.map((s) => (
              <tr key={s.shift_id} className="border-b border-[var(--line)]">
                <td className="py-2 pe-3">
                  {s.cashier} <span className="text-xs text-[var(--muted)]">{s.terminal}</span>
                </td>
                <td className="py-2 pe-3">{t(`led.shiftStatus.${s.status}`)}</td>
                <td className="py-2 pe-3 text-end"><Amount value={s.opening} /></td>
                <td className="py-2 pe-3 text-end"><Amount value={s.expected} /></td>
                <td className="py-2 pe-3 text-end"><Amount value={s.counted} /></td>
                <td className="py-2 pe-3 text-end"><Amount value={s.difference} /></td>
              </tr>
            ))}
          </DataTable>
          <p className="mt-2 text-sm">
            {t("led.rec.safe")}: <Amount value={data.safe_balance} strong /> · {t("led.rec.openShifts", { count: data.open_shifts })} ·{" "}
            {t("led.rec.unreviewed", { count: data.unreviewed_shifts })}
          </p>
          {data.deposits.length > 0 ? (
            <ul className="mt-2 text-sm">
              {data.deposits.map((d) => (
                <li key={d.id}>
                  {t("led.rec.deposit")} <Amount value={d.amount_halalas} /> · {d.reference}
                </li>
              ))}
            </ul>
          ) : null}
          <div className="no-print mt-3 flex flex-wrap items-end gap-2">
            <div>
              <label htmlFor="dep-amount">{t("led.rec.depositAmount")}</label>
              <input id="dep-amount" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
            </div>
            <div className="min-w-48 flex-1">
              <label htmlFor="dep-ref">{t("led.rec.depositRef")}</label>
              <input id="dep-ref" value={reference} onChange={(e) => setReference(e.target.value)} />
            </div>
            <Button variant="ghost" disabled={!(Number(amount) > 0) || reference.trim().length < 2} onClick={deposit}>
              {t("led.rec.recordDeposit")}
            </Button>
          </div>
        </>
      ) : null}
    </Card>
  );
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function StatementSection({ entity, accounts }: { entity: string; accounts: LedgerAccount[] }) {
  const { t, locale } = useI18n();
  const [account, setAccount] = useState("");
  const [source, setSource] = useState<StatementSource>("bank");
  const [imports, setImports] = useState<Array<{ id: string; account_id: string; file_name: string; imported_at: string; line_count: number }>>([]);
  const [current, setCurrent] = useState<string | null>(null);
  const [lines, setLines] = useState<StatementSuggestion[]>([]);
  const [error, setError] = useState("");
  const [pending, setPending] = useState<{ name: string; text: string; rows: string[][] } | null>(null);
  const [mapping, setMapping] = useState<ColumnMapping>(EMPTY_MAPPING);
  const accountId = account || accounts.find((a) => a.subclass === "cash" && a.code.startsWith("115"))?.id || accounts[0]?.id || "";
  const loadImports = useCallback(() => {
    listImports(entity).then(setImports).catch((err) => setError(errorMessage(err)));
  }, [entity]);
  useEffect(loadImports, [loadImports]);
  const loadLines = useCallback(() => {
    if (current) getStatementSuggestions(current).then(setLines).catch((err) => setError(errorMessage(err)));
  }, [current]);
  useEffect(loadLines, [loadLines]);

  const onFile = async (file: File | undefined) => {
    if (!file) return;
    try {
      const text = await file.text();
      const rows = parseCsv(text);
      if (rows.length === 0) throw new Error(t("led.rec.csvEmpty"));
      setPending({ name: file.name, text, rows });
      setMapping(loadMapping(source));
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const mapped = pending ? mapRows(pending.rows, mapping) : null;
  const blocking = mapped?.issues.some((i) => i.blocking) ?? true;
  const confirmImport = async () => {
    if (!pending || !mapped) return;
    try {
      if (mapped.lines.length === 0) throw new Error(t("led.rec.csvEmpty"));
      const lines = mapped.lines.map((l) => ({ date: l.date, description: l.description, amount_halalas: l.amount_halalas, reference: l.reference }));
      const id = await importStatement(accountId, source, pending.name, await sha256(pending.text), lines);
      saveMapping(source, mapping);
      setPending(null);
      setCurrent(id);
      loadImports();
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const match = async (line: string, journalLine: string | null, ignore: string | null) => {
    try {
      await matchStatementLine(line, journalLine, ignore);
      loadLines();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="statement-import">
      <h3 className="font-display text-lg">{t("led.rec.statements")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.rec.statementsHint")}</p>
      <div className="no-print mt-2 flex flex-wrap items-end gap-3">
        <div className="min-w-56">
          <label htmlFor="stm-account">{t("led.col.account")}</label>
          <select id="stm-account" value={accountId} onChange={(e) => setAccount(e.target.value)}>
            {accounts.map((a) => (
              <option key={a.id} value={a.id}>
                {a.code} {accountName(a, locale)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="stm-source">{t("led.rec.source")}</label>
          <select id="stm-source" value={source} onChange={(e) => setSource(e.target.value as StatementSource)}>
            {(["bank", "hala", "mada", "visa", "other"] as StatementSource[]).map((v) => (
              <option key={v} value={v}>
                {t(`led.rec.sources.${v}`)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="stm-file">{t("led.rec.file")}</label>
          <input id="stm-file" type="file" accept=".csv,text/csv" onChange={(e) => onFile(e.target.files?.[0])} />
        </div>
      </div>
      {pending ? <MappingPanel pending={pending} mapping={mapping} onChange={setMapping} issues={mapped?.issues ?? []} lineCount={mapped?.lines.length ?? 0} blocking={blocking} onImport={confirmImport} onCancel={() => setPending(null)} /> : null}
      <ErrorText error={error} />
      {imports.length > 0 ? (
        <ul className="mt-3 flex flex-wrap gap-2 text-sm">
          {imports.map((i) => (
            <li key={i.id}>
              <button type="button" onClick={() => setCurrent(i.id)} className={`rounded-xl px-3 py-1 ring-1 ring-[var(--line)] ${current === i.id ? "bg-[var(--ink)] text-white" : ""}`}>
                {i.file_name} ({i.line_count})
              </button>
            </li>
          ))}
        </ul>
      ) : null}
      {current ? (
        <DataTable head={[{ label: t("led.col.date") }, { label: t("led.col.description") }, { label: t("led.col.amount"), end: true }, { label: t("led.rec.match") }]}>
          {lines.map((l) => (
            <tr key={l.statement_line_id} className="border-b border-[var(--line)] align-top">
              <td className="py-2 pe-3">{l.value_date}</td>
              <td className="py-2 pe-3">
                {l.description} <span className="text-xs text-[var(--muted)]">{l.reference}</span>
              </td>
              <td className="py-2 pe-3 text-end"><Amount value={l.amount} /></td>
              <td className="py-2 pe-3">
                {l.match_status !== "unmatched" ? (
                  <span className="text-xs font-semibold">{t(`led.rec.matchStatus.${l.match_status}`)}</span>
                ) : (
                  <div className="flex flex-wrap gap-1">
                    {l.candidates.slice(0, 3).map((c) => (
                      <button key={c.journal_line_id} type="button" className="rounded-lg bg-emerald-50 px-2 py-1 text-xs" onClick={() => match(l.statement_line_id, c.journal_line_id, null)}>
                        {c.entry_number} · {c.entry_date}
                      </button>
                    ))}
                    <button type="button" className="rounded-lg px-2 py-1 text-xs ring-1 ring-[var(--line)]" onClick={() => match(l.statement_line_id, null, t("led.rec.ignoredNote"))}>
                      {t("led.rec.ignore")}
                    </button>
                  </div>
                )}
              </td>
            </tr>
          ))}
        </DataTable>
      ) : null}
    </Card>
  );
}

function AccountReconciliationSection({ entity, accounts }: { entity: string; accounts: LedgerAccount[] }) {
  const { t, locale } = useI18n();
  const [periods, setPeriods] = useState<AccountingPeriod[]>([]);
  const [period, setPeriod] = useState("");
  const [account, setAccount] = useState("");
  const [balance, setBalance] = useState("");
  const [explanation, setExplanation] = useState("");
  const [done, setDone] = useState<ReconciliationRow[]>([]);
  const [unsettled, setUnsettled] = useState<UnsettledPayment[] | null>(null);
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [error, setError] = useState("");
  useEffect(() => {
    listPeriods(entity).then(setPeriods).catch((err) => setError(errorMessage(err)));
  }, [entity]);
  const periodId = period || periods.find((p) => p.status === "open")?.id || "";
  const load = useCallback(() => {
    if (periodId) listReconciliations(periodId).then(setDone).catch((err) => setError(errorMessage(err)));
  }, [periodId]);
  useEffect(load, [load]);
  const byId = new Map(accounts.map((a) => [a.id, a]));
  const accountId = account || accounts[0]?.id || "";
  const loadUnsettled = async () => {
    try {
      const rows = await listUnsettledPayments(periodId, accountId);
      setUnsettled(rows);
      setPicked(new Set(rows.map((r) => r.payment_id)));
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const pickedTotal = (unsettled ?? []).filter((p) => picked.has(p.payment_id)).reduce((n, p) => n + p.amount, 0);
  const save = async () => {
    try {
      const chosen = (unsettled ?? []).filter((p) => picked.has(p.payment_id));
      const items: ReconciliationItemInput[] = chosen.length
        ? [{ kind: "outstanding_settlement", amount_halalas: chosen.reduce((n, p) => n + p.amount, 0), payment_ids: chosen.map((p) => p.payment_id) }]
        : [];
      await reconcileWithItems(periodId, accountId, sarToHalalas(Number(balance)), items, explanation);
      setUnsettled(null);
      setPicked(new Set());
      setBalance("");
      setExplanation("");
      setError("");
      load();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="account-reconciliation">
      <h3 className="font-display text-lg">{t("led.rec.accounts")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.rec.accountsHint")}</p>
      <div className="no-print mt-2 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <div>
          <label htmlFor="rc-period">{t("led.periods.period")}</label>
          <select id="rc-period" value={periodId} onChange={(e) => setPeriod(e.target.value)}>
            {periods.map((p) => (
              <option key={p.id} value={p.id}>
                {p.period_start.slice(0, 7)} · {t(`led.periodStatus.${p.status}`)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="rc-account">{t("led.col.account")}</label>
          <select id="rc-account" value={accountId} onChange={(e) => setAccount(e.target.value)}>
            {accounts.map((a) => (
              <option key={a.id} value={a.id}>
                {a.code} {accountName(a, locale)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="rc-balance">{t("led.rec.statementBalance")}</label>
          <input id="rc-balance" inputMode="decimal" value={balance} onChange={(e) => setBalance(e.target.value)} />
        </div>
        <div>
          <label htmlFor="rc-explain">{t("led.rec.explanation")}</label>
          <input id="rc-explain" value={explanation} onChange={(e) => setExplanation(e.target.value)} />
        </div>
      </div>
      <div className="no-print mt-3">
        <Button variant="ghost" disabled={!periodId || !accountId} onClick={loadUnsettled}>
          {t("rel.rec.loadUnsettled")}
        </Button>
        <p className="mt-1 text-xs text-[var(--muted)]">{t("rel.rec.unsettledHint")}</p>
        {unsettled ? (
          unsettled.length === 0 ? (
            <p className="mt-2 text-sm">{t("rel.rec.noUnsettled")}</p>
          ) : (
            <div className="mt-2" data-testid="unsettled-payments">
              {unsettled.map((p) => (
                <label key={p.payment_id} className="flex items-center gap-2 text-sm">
                  <input
                    type="checkbox"
                    className="w-auto"
                    checked={picked.has(p.payment_id)}
                    onChange={(e) => {
                      const next = new Set(picked);
                      if (e.target.checked) next.add(p.payment_id);
                      else next.delete(p.payment_id);
                      setPicked(next);
                    }}
                  />
                  <span>
                    {p.business_date} · {p.method} · {p.reference ?? ""}
                  </span>
                  <Amount value={p.amount} />
                </label>
              ))}
              <p className="mt-1 text-sm font-semibold">
                {t("rel.rec.explainedBy")}: <Amount value={pickedTotal} />
              </p>
            </div>
          )
        ) : null}
      </div>
      <Button className="mt-3" variant="ghost" disabled={!periodId || balance.trim() === ""} onClick={save}>
        {t("led.rec.saveReconciliation")}
      </Button>
      <ErrorText error={error} />
      <DataTable head={[{ label: t("led.col.account") }, { label: t("led.rec.ledgerBalance"), end: true }, { label: t("led.rec.statementBalance"), end: true }, { label: t("led.rec.difference"), end: true }, { label: t("rel.rec.explained"), end: true }, { label: t("rel.rec.unexplained"), end: true }, { label: t("led.rec.explanation") }]}>
        {done.map((r) => {
          const a = byId.get(r.account_id);
          return (
            <tr key={r.account_id} className="border-b border-[var(--line)]">
              <td className="py-2 pe-3">{a ? `${a.code} ${accountName(a, locale)}` : r.account_id}</td>
              <td className="py-2 pe-3 text-end"><Amount value={r.ledger_balance_halalas} /></td>
              <td className="py-2 pe-3 text-end"><Amount value={r.statement_balance_halalas} /></td>
              <td className="py-2 pe-3 text-end"><Amount value={r.difference_halalas} /></td>
              <td className="py-2 pe-3 text-end"><Amount value={r.explained_halalas} /></td>
              <td className={`py-2 pe-3 text-end ${(r.unexplained_halalas ?? -r.difference_halalas) !== 0 ? "font-semibold text-amber-800" : ""}`} data-testid="unexplained">
                <Amount value={r.unexplained_halalas ?? -r.difference_halalas} />
              </td>
              <td className="py-2 pe-3">{r.explanation ?? ""}</td>
            </tr>
          );
        })}
      </DataTable>
    </Card>
  );
}

const MAPPING_FIELDS = ["date", "description", "reference", "amount", "moneyIn", "moneyOut", "gross", "fee", "transactionDate"] as const;

function loadMapping(source: string): ColumnMapping {
  try {
    const saved = localStorage.getItem(`kakyah-statement-mapping-${source}`);
    return saved ? { ...EMPTY_MAPPING, ...(JSON.parse(saved) as Partial<ColumnMapping>) } : EMPTY_MAPPING;
  } catch {
    return EMPTY_MAPPING;
  }
}

function saveMapping(source: string, mapping: ColumnMapping): void {
  localStorage.setItem(`kakyah-statement-mapping-${source}`, JSON.stringify(mapping));
}

/** The person maps the columns of the real file (no provider format is assumed), checks the findings, then imports. */
function MappingPanel({
  pending,
  mapping,
  onChange,
  issues,
  lineCount,
  blocking,
  onImport,
  onCancel,
}: {
  pending: { name: string; rows: string[][] };
  mapping: ColumnMapping;
  onChange: (m: ColumnMapping) => void;
  issues: Issue[];
  lineCount: number;
  blocking: boolean;
  onImport: () => void;
  onCancel: () => void;
}) {
  const { t } = useI18n();
  const width = Math.max(...pending.rows.slice(0, 20).map((r) => r.length));
  const header = mapping.hasHeader ? pending.rows[0] : undefined;
  const columnLabel = (i: number) => `${i + 1}${header?.[i] ? ` · ${header[i]}` : ""}`;
  return (
    <div className="mt-3 rounded-xl p-3 ring-1 ring-[var(--line)]" data-testid="statement-mapping">
      <p className="font-semibold">{pending.name}</p>
      <p className="text-xs text-[var(--muted)]">{t("rel.imp.hint")}</p>
      <div className="mt-2 grid gap-2 sm:grid-cols-3 lg:grid-cols-5">
        {MAPPING_FIELDS.map((field) => (
          <div key={field}>
            <label htmlFor={`map-${field}`}>{t(`rel.imp.fields.${field}`)}</label>
            <select
              id={`map-${field}`}
              value={mapping[field] === null ? "" : String(mapping[field])}
              onChange={(e) => onChange({ ...mapping, [field]: e.target.value === "" ? (field === "date" ? 0 : null) : Number(e.target.value) })}
            >
              {field !== "date" ? <option value="">{t("rel.imp.none")}</option> : null}
              {Array.from({ length: width }, (_, i) => (
                <option key={i} value={i}>
                  {columnLabel(i)}
                </option>
              ))}
            </select>
          </div>
        ))}
        <div>
          <label htmlFor="map-date-format">{t("rel.imp.dateFormat")}</label>
          <select id="map-date-format" value={mapping.dateFormat} onChange={(e) => onChange({ ...mapping, dateFormat: e.target.value as DateFormat })}>
            {(["YYYY-MM-DD", "DD/MM/YYYY", "MM/DD/YYYY"] as DateFormat[]).map((f) => (
              <option key={f} value={f}>
                {f}
              </option>
            ))}
          </select>
        </div>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" className="w-auto" checked={mapping.hasHeader} onChange={(e) => onChange({ ...mapping, hasHeader: e.target.checked })} />
          {t("rel.imp.hasHeader")}
        </label>
      </div>
      <p className="mt-2 text-sm" data-testid="mapping-summary" data-lines={lineCount} data-issues={issues.length}>
        {t("rel.imp.summary", { lines: lineCount, issues: issues.length })}
      </p>
      {issues.length > 0 ? (
        <ul className="mt-1 max-h-48 overflow-auto text-sm">
          {issues.map((i, n) => (
            <li key={n} className={i.blocking ? "font-semibold text-amber-900" : ""}>
              {t("rel.imp.row", { row: i.row })}: {t(`rel.imp.issues.${i.kind}`)}
            </li>
          ))}
        </ul>
      ) : null}
      <div className="mt-2 flex gap-2">
        <Button variant="secondary" disabled={blocking || lineCount === 0} onClick={onImport}>
          {t("rel.imp.import")}
        </Button>
        <Button variant="ghost" onClick={onCancel}>
          {t("rel.imp.cancel")}
        </Button>
      </div>
    </div>
  );
}
