"use client";

import { useCallback, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { DataTable, ErrorText, FinanceSection, ScopeFilters, errorMessage, useLedgerScope } from "@/components/finance/ledgerUi";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  closePeriod,
  decideReopen,
  getChecklist,
  listPeriods,
  listProblemEvents,
  listReopenRequests,
  requestReopen,
  retryEvents,
  type AccountingPeriod,
  type PeriodChecklist,
  type PostingEvent,
} from "@/services/ledger";

export default function PeriodsPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.period.close", "finance.journal.post"]} title={t("led.periods.title")} subtitle={t("led.periods.subtitle")}>
      <Periods />
      <PostingQueue />
    </FinanceSection>
  );
}

function Periods() {
  const { t } = useI18n();
  const { access } = useAccess();
  const scope = useLedgerScope();
  const [periods, setPeriods] = useState<AccountingPeriod[]>([]);
  const [selected, setSelected] = useState("");
  const [checklist, setChecklist] = useState<PeriodChecklist | null>(null);
  const [requests, setRequests] = useState<Array<{ id: string; period_id: string; reason: string; status: string; requested_by: string }>>([]);
  const [reason, setReason] = useState("");
  const [error, setError] = useState("");
  const entity = scope.entity;
  const canClose = Boolean(entity?.can.includes("finance.period.close"));

  const load = useCallback(() => {
    if (!entity) return;
    listPeriods(entity.id)
      .then(async (p) => {
        setPeriods(p);
        setRequests(p.length ? await listReopenRequests(p.map((x) => x.id)) : []);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [entity]);
  useEffect(load, [load]);
  const periodId = selected || periods.find((p) => p.status === "open")?.id || periods[0]?.id || "";
  const period = periods.find((p) => p.id === periodId);
  const loadChecklist = useCallback(() => {
    setChecklist(null);
    if (periodId) getChecklist(periodId).then(setChecklist).catch((err) => setError(errorMessage(err)));
  }, [periodId]);
  useEffect(loadChecklist, [loadChecklist]);

  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      setError("");
      setReason("");
      load();
      loadChecklist();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const pending = requests.filter((r) => r.status === "pending");

  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} />
      <ErrorText error={error} />
      {entity ? (
        <div className="grid gap-4 lg:grid-cols-[280px_1fr]">
          <Card>
            <h3 className="font-display text-lg">{t("led.periods.months")}</h3>
            <ul className="mt-2 space-y-1">
              {periods.map((p) => (
                <li key={p.id}>
                  <button
                    type="button"
                    onClick={() => setSelected(p.id)}
                    className={`flex w-full justify-between rounded-xl px-3 py-2 text-sm ${p.id === periodId ? "bg-[var(--ink)] text-white" : "hover:bg-[var(--paper)]"}`}
                  >
                    <span dir="ltr">{p.period_start.slice(0, 7)}</span>
                    <span>{t(`led.periodStatus.${p.status}`)}</span>
                  </button>
                </li>
              ))}
            </ul>
            {periods.length === 0 ? <p className="mt-2 text-sm text-[var(--muted)]">{t("led.periods.none")}</p> : null}
          </Card>
          <Card data-testid="period-checklist">
            {period && checklist ? (
              <>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <h3 className="font-display text-lg" dir="auto">
                    {period.period_start} – {period.period_end}
                  </h3>
                  <span className={`rounded-full px-3 py-1 text-xs font-bold ${period.status === "closed" ? "bg-emerald-50 text-emerald-800" : "bg-amber-50 text-amber-900"}`}>
                    {t(`led.periodStatus.${period.status}`)}
                  </span>
                </div>
                <ul className="mt-3 space-y-2">
                  {checklist.checks.map((c) => (
                    <li key={c.code} className="flex items-center justify-between gap-2 rounded-xl bg-[var(--paper)] px-3 py-2 text-sm" data-check={c.code} data-ok={c.ok}>
                      <span>
                        <span aria-hidden className={c.ok ? "text-emerald-700" : "text-red-700"}>
                          {c.ok ? "✓" : "✗"}
                        </span>{" "}
                        {t(`led.check.${c.code}`)}
                      </span>
                      {!c.ok && c.count > 0 ? <span className="font-semibold">{c.count}</span> : null}
                    </li>
                  ))}
                </ul>
                {canClose && period.status === "open" ? (
                  <div className="no-print mt-3">
                    <Button disabled={!checklist.ready} onClick={() => run(() => closePeriod(period.id))}>
                      {t("led.periods.close")}
                    </Button>
                    {!checklist.ready ? <p className="mt-1 text-xs text-[var(--muted)]">{t("led.periods.notReady")}</p> : null}
                  </div>
                ) : null}
                {canClose && period.status === "closed" && !pending.some((r) => r.period_id === period.id) ? (
                  <div className="no-print mt-3 flex flex-wrap items-end gap-2">
                    <div className="min-w-64 flex-1">
                      <label htmlFor="reopen-reason">{t("led.periods.reopenReason")}</label>
                      <input id="reopen-reason" value={reason} onChange={(e) => setReason(e.target.value)} />
                    </div>
                    <Button variant="ghost" disabled={reason.trim().length < 5} onClick={() => run(() => requestReopen(period.id, reason))}>
                      {t("led.periods.requestReopen")}
                    </Button>
                  </div>
                ) : null}
              </>
            ) : (
              <p className="text-sm text-[var(--muted)]">{t("loading")}</p>
            )}
          </Card>
        </div>
      ) : null}
      {pending.length > 0 ? (
        <Card data-testid="reopen-requests">
          <h3 className="font-display text-lg">{t("led.periods.reopenRequests")}</h3>
          <ul className="mt-2 space-y-2">
            {pending.map((r) => {
              const p = periods.find((x) => x.id === r.period_id);
              const mine = r.requested_by === access.userId;
              return (
                <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-[var(--paper)] px-3 py-2 text-sm">
                  <span>
                    <span dir="ltr">{p?.period_start.slice(0, 7)}</span> · {r.reason}
                  </span>
                  {mine ? (
                    <span className="text-xs font-semibold text-amber-900">{t("led.periods.ownRequest")}</span>
                  ) : canClose ? (
                    <span className="flex gap-2">
                      <Button variant="secondary" onClick={() => run(() => decideReopen(r.id, true, ""))}>
                        {t("led.approve")}
                      </Button>
                      <Button variant="danger" onClick={() => run(() => decideReopen(r.id, false, ""))}>
                        {t("led.reject")}
                      </Button>
                    </span>
                  ) : null}
                </li>
              );
            })}
          </ul>
        </Card>
      ) : null}
    </div>
  );
}

function PostingQueue() {
  const { t } = useI18n();
  const [events, setEvents] = useState<PostingEvent[]>([]);
  const [result, setResult] = useState("");
  const [error, setError] = useState("");
  const load = useCallback(() => {
    listProblemEvents()
      .then(setEvents)
      .catch((err) => setError(errorMessage(err)));
  }, []);
  useEffect(load, [load]);
  const retry = async () => {
    try {
      const r = await retryEvents(null);
      setResult(Object.entries(r ?? {}).map(([k, v]) => `${t(`led.eventStatus.${k}`)}: ${v}`).join(" · ") || t("led.queue.nothing"));
      setError("");
      load();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card id="queue" data-testid="posting-queue">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 className="font-display text-lg">{t("led.queue.title")}</h3>
          <p className="text-sm text-[var(--muted)]">{t("led.queue.hint")}</p>
        </div>
        <Button variant="ghost" onClick={retry}>
          {t("led.queue.retry")}
        </Button>
      </div>
      {result ? <p className="mt-2 text-sm text-emerald-800">{result}</p> : null}
      <ErrorText error={error} />
      <DataTable head={[{ label: t("led.col.date") }, { label: t("led.col.source") }, { label: t("led.col.status") }, { label: t("led.queue.attempts"), end: true }, { label: t("led.queue.reason") }]}>
        {events.map((e) => (
          <tr key={e.id} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">{e.event_date ?? ""}</td>
            <td className="py-2 pe-3">
              {t(`led.source.${e.source_type}`)} · {e.source_event}
            </td>
            <td className="py-2 pe-3">{t(`led.eventStatus.${e.status}`)}</td>
            <td className="py-2 pe-3 text-end tabular-nums">{e.attempts}</td>
            <td className="py-2 pe-3 text-xs">{e.last_error ?? ""}</td>
          </tr>
        ))}
      </DataTable>
      {events.length === 0 ? <p className="py-3 text-sm text-[var(--muted)]">{t("led.queue.empty")}</p> : null}
    </Card>
  );
}
