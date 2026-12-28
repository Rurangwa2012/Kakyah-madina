"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { Button, Card } from "@/components/ui";
import { EntryDetailPanel } from "@/components/finance/EntryDetailPanel";
import {
  Amount,
  DataTable,
  ErrorText,
  FinanceSection,
  ScopeFilters,
  accountName,
  errorMessage,
  todayKey,
  useLedgerScope,
} from "@/components/finance/ledgerUi";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  approveJournal,
  listAccounts,
  listDrafts,
  prepareJournal,
  rejectJournal,
  type JournalDraft,
  type LedgerAccount,
} from "@/services/ledger";
import { sarToHalalas } from "@/utils/money";

export default function JournalsPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.journal.post", "finance.adjustment.approve"]} title={t("led.journals.title")} subtitle={t("led.journals.subtitle")}>
      <Journals />
    </FinanceSection>
  );
}

function Journals() {
  const { t, locale } = useI18n();
  const { access } = useAccess();
  const scope = useLedgerScope();
  const [accounts, setAccounts] = useState<LedgerAccount[]>([]);
  const [drafts, setDrafts] = useState<JournalDraft[]>([]);
  const [error, setError] = useState("");
  const [entry, setEntry] = useState<string | null>(null);
  const entity = scope.entity;
  const canApprove = Boolean(entity?.can.includes("finance.adjustment.approve") || entity?.businesses.some((b) => b.can.includes("finance.adjustment.approve")));
  const canPrepare = Boolean(entity?.businesses.some((b) => b.can.includes("finance.journal.post")));

  const load = useCallback(() => {
    if (!entity) return;
    Promise.all([listAccounts(entity.id), listDrafts()])
      .then(([a, d]) => {
        setAccounts(a);
        setDrafts(d.filter((x) => entity.businesses.some((b) => b.id === x.business_id)));
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [entity]);
  useEffect(load, [load]);

  const byId = useMemo(() => new Map(accounts.map((a) => [a.id, a])), [accounts]);
  const label = (id: string) => {
    const a = byId.get(id);
    return a ? `${a.code} ${accountName(a, locale)}` : id;
  };
  const waiting = drafts.filter((d) => d.status === "submitted");
  const decided = drafts.filter((d) => d.status !== "submitted").slice(0, 20);

  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} />
      <ErrorText error={error} />
      <Card data-testid="journals-waiting">
        <h3 className="font-display text-lg">{t("led.journals.waiting")}</h3>
        {waiting.length === 0 ? <p className="mt-2 text-sm text-[var(--muted)]">{t("led.journals.none")}</p> : null}
        <div className="mt-3 space-y-3">
          {waiting.map((d) => (
            <DraftCard key={d.id} draft={d} label={label} mine={d.prepared_by === access.userId} canApprove={canApprove} onDone={load} />
          ))}
        </div>
      </Card>
      {canPrepare && entity ? <PrepareJournal accounts={accounts.filter((a) => a.active)} businesses={entity.businesses.filter((b) => b.can.includes("finance.journal.post"))} onDone={load} startDate={entity.ledger_start_date} /> : null}
      <Card>
        <h3 className="font-display text-lg">{t("led.journals.recent")}</h3>
        <DataTable
          head={[
            { label: t("led.col.date") },
            { label: t("led.col.kind") },
            { label: t("led.col.description") },
            { label: t("led.col.status") },
            { label: t("led.col.entry") },
          ]}
        >
          {decided.map((d) => (
            <tr key={d.id} className="border-b border-[var(--line)]">
              <td className="py-2 pe-3">{d.entry_date}</td>
              <td className="py-2 pe-3">{t(`led.kind.${d.kind}`)}</td>
              <td className="py-2 pe-3">
                {d.description}
                {d.decision_note ? <span className="block text-xs text-[var(--muted)]">{d.decision_note}</span> : null}
              </td>
              <td className="py-2 pe-3">{t(`led.draftStatus.${d.status}`)}</td>
              <td className="py-2 pe-3">
                {d.journal_entry_id ? (
                  <button type="button" className="underline" onClick={() => setEntry(d.journal_entry_id)}>
                    {t("led.journals.open")}
                  </button>
                ) : null}
              </td>
            </tr>
          ))}
        </DataTable>
      </Card>
      {entry ? <EntryDetailPanel entryId={entry} onClose={() => setEntry(null)} onOpenEntry={setEntry} /> : null}
    </div>
  );
}

function DraftCard({
  draft,
  label,
  mine,
  canApprove,
  onDone,
}: {
  draft: JournalDraft;
  label: (id: string) => string;
  mine: boolean;
  canApprove: boolean;
  onDone: () => void;
}) {
  const { t } = useI18n();
  const [note, setNote] = useState("");
  const [error, setError] = useState("");
  const total = draft.lines.reduce((s, l) => s + (l.debit ?? 0), 0);
  const act = async (approve: boolean) => {
    try {
      if (approve) await approveJournal(draft.id, note);
      else await rejectJournal(draft.id, note);
      onDone();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <div className="rounded-xl bg-[var(--paper)] p-3" data-testid="journal-draft">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="font-semibold">
          {t(`led.kind.${draft.kind}`)} · {draft.entry_date} · {draft.description}
        </p>
        <Amount value={total} strong />
      </div>
      {draft.evidence_reference ? <p className="text-xs text-[var(--muted)]">{t("led.journals.evidence")}: {draft.evidence_reference}</p> : null}
      <ul className="mt-2 space-y-1 text-sm">
        {draft.lines.map((l, i) => (
          <li key={i} className="flex justify-between gap-2">
            <span>{label(l.account_id)}</span>
            <span>
              {l.debit ? <>{t("led.col.debit")} <Amount value={l.debit} /></> : null}
              {l.credit ? <>{t("led.col.credit")} <Amount value={l.credit} /></> : null}
            </span>
          </li>
        ))}
      </ul>
      {canApprove ? (
        mine ? (
          <p className="mt-2 text-xs font-semibold text-amber-900">{t("led.journals.ownDraft")}</p>
        ) : (
          <div className="no-print mt-3 flex flex-wrap items-end gap-2">
            <div className="min-w-56 flex-1">
              <label htmlFor={`note-${draft.id}`}>{t("led.journals.note")}</label>
              <input id={`note-${draft.id}`} value={note} onChange={(e) => setNote(e.target.value)} />
            </div>
            <Button variant="secondary" onClick={() => act(true)}>
              {t("led.approve")}
            </Button>
            <Button variant="danger" disabled={note.trim().length < 3} onClick={() => act(false)}>
              {t("led.reject")}
            </Button>
          </div>
        )
      ) : null}
      <ErrorText error={error} />
    </div>
  );
}

interface LineDraft {
  account_id: string;
  debit: string;
  credit: string;
  memo: string;
}

const emptyLine = (): LineDraft => ({ account_id: "", debit: "", credit: "", memo: "" });

function PrepareJournal({
  accounts,
  businesses,
  startDate,
  onDone,
}: {
  accounts: LedgerAccount[];
  businesses: Array<{ id: string; name: string; name_ar?: string | null; name_ms?: string | null }>;
  startDate: string | null;
  onDone: () => void;
}) {
  const { t, locale } = useI18n();
  const [business, setBusiness] = useState(businesses[0]?.id ?? "");
  const [kind, setKind] = useState<"manual" | "opening" | "adjustment">("manual");
  const [date, setDate] = useState(todayKey());
  const [description, setDescription] = useState("");
  const [evidence, setEvidence] = useState("");
  const [lines, setLines] = useState<LineDraft[]>([emptyLine(), emptyLine()]);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const toH = (v: string) => (v.trim() === "" ? 0 : sarToHalalas(Number(v)));
  const debit = lines.reduce((s, l) => s + toH(l.debit), 0);
  const credit = lines.reduce((s, l) => s + toH(l.credit), 0);
  const balanced = debit > 0 && debit === credit;
  const set = (i: number, patch: Partial<LineDraft>) => setLines((ls) => ls.map((l, j) => (j === i ? { ...l, ...patch } : l)));

  const submit = async () => {
    try {
      await prepareJournal({
        business,
        kind,
        date: kind === "opening" && startDate ? startDate : date,
        description,
        evidence,
        lines: lines
          .filter((l) => l.account_id && (toH(l.debit) > 0 || toH(l.credit) > 0))
          .map((l) => ({ account_id: l.account_id, debit: toH(l.debit) || undefined, credit: toH(l.credit) || undefined, memo: l.memo })),
      });
      setMessage(t("led.journals.sent"));
      setError("");
      setDescription("");
      setEvidence("");
      setLines([emptyLine(), emptyLine()]);
      onDone();
    } catch (err) {
      setError(errorMessage(err));
    }
  };

  return (
    <Card data-testid="journal-form">
      <h3 className="font-display text-lg">{t("led.journals.prepare")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.journals.prepareHint")}</p>
      <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <div>
          <label htmlFor="jn-business">{t("led.scope.business")}</label>
          <select id="jn-business" value={business} onChange={(e) => setBusiness(e.target.value)}>
            {businesses.map((b) => (
              <option key={b.id} value={b.id}>
                {(locale === "ar" ? b.name_ar : locale === "ms" ? b.name_ms : null) || b.name}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="jn-kind">{t("led.col.kind")}</label>
          <select id="jn-kind" value={kind} onChange={(e) => setKind(e.target.value as typeof kind)}>
            <option value="manual">{t("led.kind.manual")}</option>
            <option value="adjustment">{t("led.kind.adjustment")}</option>
            <option value="opening">{t("led.kind.opening")}</option>
          </select>
        </div>
        <div>
          <label htmlFor="jn-date">{t("led.col.date")}</label>
          <input id="jn-date" type="date" value={kind === "opening" && startDate ? startDate : date} disabled={kind === "opening"} onChange={(e) => setDate(e.target.value)} />
        </div>
        <div>
          <label htmlFor="jn-evidence">{t("led.journals.evidence")}</label>
          <input id="jn-evidence" value={evidence} onChange={(e) => setEvidence(e.target.value)} />
        </div>
        <div className="sm:col-span-2 lg:col-span-4">
          <label htmlFor="jn-description">{t("led.col.description")}</label>
          <input id="jn-description" value={description} onChange={(e) => setDescription(e.target.value)} />
        </div>
      </div>
      {kind === "opening" ? <p className="mt-2 rounded-xl bg-amber-50 px-3 py-2 text-sm text-amber-900">{t("led.journals.openingWarning")}</p> : null}
      <div className="mt-3 space-y-2">
        {lines.map((l, i) => (
          <div key={i} className="grid gap-2 sm:grid-cols-[2fr_1fr_1fr_2fr_auto]">
            <select aria-label={t("led.col.account")} value={l.account_id} onChange={(e) => set(i, { account_id: e.target.value })}>
              <option value="">{t("led.journals.chooseAccount")}</option>
              {accounts.map((a) => (
                <option key={a.id} value={a.id}>
                  {a.code} {accountName(a, locale)}
                </option>
              ))}
            </select>
            <input aria-label={t("led.col.debit")} placeholder={t("led.col.debit")} inputMode="decimal" value={l.debit} onChange={(e) => set(i, { debit: e.target.value, credit: e.target.value ? "" : l.credit })} />
            <input aria-label={t("led.col.credit")} placeholder={t("led.col.credit")} inputMode="decimal" value={l.credit} onChange={(e) => set(i, { credit: e.target.value, debit: e.target.value ? "" : l.debit })} />
            <input aria-label={t("led.col.memo")} placeholder={t("led.col.memo")} value={l.memo} onChange={(e) => set(i, { memo: e.target.value })} />
            <button type="button" className="rounded-xl px-3 text-sm ring-1 ring-[var(--line)]" onClick={() => setLines((ls) => ls.filter((_, j) => j !== i))} disabled={lines.length <= 2}>
              {t("led.remove")}
            </button>
          </div>
        ))}
      </div>
      <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
        <button type="button" className="rounded-xl px-3 py-2 text-sm font-semibold ring-1 ring-[var(--line)]" onClick={() => setLines((ls) => [...ls, emptyLine()])}>
          {t("led.journals.addLine")}
        </button>
        <p className={`text-sm font-semibold ${balanced ? "text-emerald-800" : "text-red-700"}`} data-testid="journal-balance">
          {t("led.col.debit")} <Amount value={debit} /> · {t("led.col.credit")} <Amount value={credit} /> · {balanced ? t("led.journals.balanced") : t("led.journals.unbalanced")}
        </p>
      </div>
      <div className="mt-3 flex items-center gap-3">
        <Button disabled={!balanced || description.trim().length < 3 || !business} onClick={submit}>
          {t("led.journals.submit")}
        </Button>
        {message ? <span className="text-sm text-emerald-800">{message}</span> : null}
      </div>
      <ErrorText error={error} />
    </Card>
  );
}
