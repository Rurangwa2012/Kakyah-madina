"use client";

import { useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { useI18n } from "@/i18n/I18nProvider";
import { getEntryDetail, prepareReversal, type EntryDetail } from "@/services/ledger";
import { Amount, DataTable, ErrorText, accountName, errorMessage, useFinancePermission } from "./ledgerUi";

/** One posted journal entry with its source document; a reversal can be prepared from here. */
export function EntryDetailPanel({ entryId, onClose, onOpenEntry }: { entryId: string; onClose: () => void; onOpenEntry: (id: string) => void }) {
  const { t, locale } = useI18n();
  const has = useFinancePermission();
  const [entry, setEntry] = useState<EntryDetail | null>(null);
  const [error, setError] = useState("");
  const [reason, setReason] = useState("");
  const [message, setMessage] = useState("");

  useEffect(() => {
    setEntry(null);
    setMessage("");
    getEntryDetail(entryId)
      .then(setEntry)
      .catch((err) => setError(errorMessage(err)));
  }, [entryId]);

  const reverse = async () => {
    try {
      await prepareReversal(entryId, reason);
      setMessage(t("led.entry.reversalSent"));
      setReason("");
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };

  return (
    <Card data-testid="entry-detail" className="border-2 border-[var(--ink)]">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="font-display text-xl" dir="ltr">
            {entry?.entry_number ?? "…"}
          </p>
          {entry ? (
            <p className="text-sm text-[var(--muted)]">
              {entry.entry_date} · {t(`led.kind.${entry.kind}`)} · {entry.description}
            </p>
          ) : null}
        </div>
        <button type="button" onClick={onClose} className="rounded-xl px-3 py-1 text-sm font-semibold ring-1 ring-[var(--line)]">
          {t("led.close")}
        </button>
      </div>
      <ErrorText error={error} />
      {entry ? (
        <div className="mt-3 space-y-3">
          <dl className="grid gap-2 text-sm sm:grid-cols-2">
            <div>
              <dt className="text-[var(--muted)]">{t("led.entry.source")}</dt>
              <dd>
                {entry.source_type ? `${t(`led.source.${entry.source_type}`)} ${entry.source_label ?? ""}` : t("led.entry.noSource")}
              </dd>
            </div>
            <div>
              <dt className="text-[var(--muted)]">{t("led.entry.dates")}</dt>
              <dd>
                {entry.source_date && entry.source_date !== entry.entry_date
                  ? t("led.entry.lateDate", { date: entry.source_date })
                  : entry.entry_date}
              </dd>
            </div>
            <div>
              <dt className="text-[var(--muted)]">{t("led.entry.preparedBy")}</dt>
              <dd>{entry.prepared_by_name ?? t("led.entry.system")}</dd>
            </div>
            <div>
              <dt className="text-[var(--muted)]">{t("led.entry.approvedBy")}</dt>
              <dd>{entry.approved_by_name ?? "—"}</dd>
            </div>
            <div className="sm:col-span-2">
              <dt className="text-[var(--muted)]">{t("led.entry.reference")}</dt>
              <dd className="break-all font-mono text-xs" dir="ltr">
                {entry.idempotency_key}
              </dd>
            </div>
          </dl>
          <DataTable
            head={[
              { label: t("led.col.account") },
              { label: t("led.col.memo") },
              { label: t("led.col.debit"), end: true },
              { label: t("led.col.credit"), end: true },
            ]}
          >
            {entry.lines.map((l) => (
              <tr key={l.line_no} className="border-b border-[var(--line)]">
                <td className="py-2 pe-3">
                  <span dir="ltr">{l.code}</span> {accountName(l, locale)}
                  {l.tax_code ? <span className="ms-2 rounded bg-[var(--paper)] px-1.5 text-xs">{t(`led.tax.${l.tax_code}`)}</span> : null}
                </td>
                <td className="py-2 pe-3 text-[var(--muted)]">{[l.subledger_label, l.memo].filter(Boolean).join(" · ")}</td>
                <td className="py-2 pe-3 text-end">{l.debit ? <Amount value={l.debit} /> : null}</td>
                <td className="py-2 pe-3 text-end">{l.credit ? <Amount value={l.credit} /> : null}</td>
              </tr>
            ))}
          </DataTable>
          {entry.reverses_entry_id ? (
            <button type="button" className="text-sm underline" onClick={() => onOpenEntry(entry.reverses_entry_id as string)}>
              {t("led.entry.reverses")}
            </button>
          ) : null}
          {entry.reversed_by ? (
            <p className="text-sm font-semibold" dir="auto">
              {t("led.entry.reversedBy", { number: entry.reversed_by })}
            </p>
          ) : null}
          {has("finance.journal.post") && !entry.reversed_by ? (
            <div className="no-print flex flex-wrap items-end gap-2 border-t border-[var(--line)] pt-3">
              <div className="min-w-64 flex-1">
                <label htmlFor="reverse-reason">{t("led.entry.reverseReason")}</label>
                <input id="reverse-reason" value={reason} onChange={(e) => setReason(e.target.value)} />
              </div>
              <Button variant="ghost" disabled={reason.trim().length < 5} onClick={reverse}>
                {t("led.entry.reverse")}
              </Button>
            </div>
          ) : null}
          {message ? <p className="text-sm text-emerald-800">{message}</p> : null}
        </div>
      ) : null}
    </Card>
  );
}
