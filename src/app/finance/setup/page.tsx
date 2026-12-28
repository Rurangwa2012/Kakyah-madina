"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { Amount, DataTable, DateField, ErrorText, FinanceSection, ScopeFilters, errorMessage, todayKey, useLedgerScope } from "@/components/finance/ledgerUi";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import type { LedgerBusiness, LedgerEntity } from "@/services/ledger";
import { activateLedger, getActivationChecklist, getCutoffReport, verifyActivation, type ActivationChecklist, type CutoffReport } from "@/services/ledgerSetup";
import { businessName } from "@/utils/businessName";

/** Where each activation item is configured. */
const CHECK_LINKS: Record<string, string> = {
  legal_name: "/admin/businesses",
  commercial_registration: "/admin/businesses",
  vat_number: "/admin/businesses",
  businesses_linked: "/admin/businesses",
  vat_status: "/finance/settings",
  vat_return_period: "/finance/settings",
  cutoff_date: "/finance/settings",
  expense_limits: "/finance/settings",
  opening_balances_posted: "/finance/opening",
  accountant_assigned: "/admin/employees",
  admin_mfa_required: "/admin/security",
};

export default function FinanceSetupPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.adjustment.approve", "finance.period.close", "finance.journal.post"]} title={t("rel.setup.title")} subtitle={t("rel.setup.subtitle")}>
      <Setup />
    </FinanceSection>
  );
}

function Setup() {
  const scope = useLedgerScope();
  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} />
      {scope.entity ? (
        <>
          <Activation entity={scope.entity} onChanged={scope.reload} />
          {scope.entity.businesses
            .filter((b) => b.can.includes("finance.reports") || b.can.includes("finance.journal.post"))
            .map((b) => (
              <Cutoff key={b.id} business={b} start={scope.entity?.ledger_start_date ?? null} />
            ))}
        </>
      ) : null}
    </div>
  );
}

function Activation({ entity, onChanged }: { entity: LedgerEntity; onChanged: () => void }) {
  const { t } = useI18n();
  const { canGroup } = useAccess();
  const [list, setList] = useState<ActivationChecklist | null>(null);
  const [note, setNote] = useState("");
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const load = useCallback(() => {
    getActivationChecklist(entity.id)
      .then((l) => {
        setList(l);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [entity.id]);
  useEffect(load, [load]);
  const run = async (fn: () => Promise<unknown>, done: string) => {
    try {
      await fn();
      setMessage(done);
      setError("");
      load();
      onChanged();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="ledger-activation">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-display text-lg">{t("rel.setup.activation")}</h3>
        <span
          data-testid="ledger-state"
          data-active={list?.active ? "true" : "false"}
          className={list?.active ? "rounded bg-emerald-50 px-2 py-1 text-sm font-semibold text-emerald-900" : "rounded bg-amber-50 px-2 py-1 text-sm font-semibold text-amber-900"}
        >
          {list?.active ? t("rel.setup.active") : t("rel.setup.inactive")}
        </span>
      </div>
      <p className="text-sm text-[var(--muted)]">{t("rel.setup.hint")}</p>
      <ul className="mt-3 space-y-1" data-testid="activation-checks">
        {list?.checks.map((c) => (
          <li key={c.code} className="flex flex-wrap items-center gap-2 text-sm" data-check={c.code} data-ok={c.ok ? "true" : "false"}>
            <span aria-hidden className={c.ok ? "text-emerald-700" : "text-amber-700"}>
              {c.ok ? "✓" : "○"}
            </span>
            <span>{t(`rel.setup.check.${c.code}`)}</span>
            {!c.ok && CHECK_LINKS[c.code] ? (
              <Link className="text-[var(--spice)] underline" href={CHECK_LINKS[c.code]}>
                {t("rel.setup.fix")}
              </Link>
            ) : null}
          </li>
        ))}
      </ul>
      {list && !list.active ? (
        <div className="no-print mt-4 space-y-3">
          {entity.can.includes("finance.adjustment.approve") ? (
            <div className="flex flex-wrap items-end gap-2">
              <div className="min-w-64 flex-1">
                <label htmlFor="act-note">{t("rel.setup.verifyNote")}</label>
                <input id="act-note" value={note} onChange={(e) => setNote(e.target.value)} />
              </div>
              <Button variant="secondary" disabled={!list.ready_for_review || note.trim().length < 5} onClick={() => run(() => verifyActivation(entity.id, note), t("rel.setup.verified"))}>
                {t("rel.setup.verify")}
              </Button>
            </div>
          ) : null}
          {canGroup("group.businesses") ? (
            <div>
              <p className="text-xs text-[var(--muted)]">{t("rel.setup.activateHint")}</p>
              <Button className="mt-2" disabled={!list.ready} onClick={() => run(() => activateLedger(entity.id), t("rel.setup.activated"))}>
                {t("rel.setup.activate")}
              </Button>
            </div>
          ) : null}
        </div>
      ) : null}
      {message ? <p className="mt-2 text-sm text-emerald-800">{message}</p> : null}
      <ErrorText error={error} />
    </Card>
  );
}

function Cutoff({ business, start }: { business: LedgerBusiness; start: string | null }) {
  const { t, locale } = useI18n();
  const [from, setFrom] = useState(start ?? "");
  const [to, setTo] = useState(todayKey());
  const [report, setReport] = useState<CutoffReport | null>(null);
  const [error, setError] = useState("");
  const run = async () => {
    try {
      setReport(await getCutoffReport(business.id, from, to));
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="cutoff-report">
      <h3 className="font-display text-lg">
        {t("rel.cutoff.title")} · {businessName(business, locale)}
      </h3>
      <p className="text-sm text-[var(--muted)]">{t("rel.cutoff.hint")}</p>
      <div className="no-print mt-2 grid gap-3 sm:grid-cols-3">
        <DateField id={`co-from-${business.id}`} label={t("led.scope.from")} value={from} onChange={setFrom} />
        <DateField id={`co-to-${business.id}`} label={t("led.scope.to")} value={to} onChange={setTo} />
        <div className="flex items-end">
          <Button variant="ghost" disabled={!from || !to} onClick={run}>
            {t("rel.cutoff.run")}
          </Button>
        </div>
      </div>
      <ErrorText error={error} />
      {report ? (
        <>
          <p className="mt-3 text-sm font-semibold" data-testid="cutoff-not-queued" data-count={report.not_queued}>
            {report.not_queued === 0 ? t("rel.cutoff.allQueued") : t("rel.cutoff.notQueued", { count: report.not_queued })}
          </p>
          <DataTable head={[{ label: t("rel.cutoff.source") }, { label: t("rel.cutoff.status") }, { label: t("rel.cutoff.records"), end: true }, { label: t("led.col.amount"), end: true }]}>
            {report.summary.map((r) => (
              <tr key={`${r.source}-${r.status}`} className="border-b border-[var(--line)]">
                <td className="py-2 pe-3">{t(`rel.cutoff.sources.${r.source}`)}</td>
                <td className="py-2 pe-3">{r.status.split(",").map((s) => t(`rel.cutoff.statuses.${s}`)).join(", ")}</td>
                <td className="py-2 pe-3 text-end">{r.records}</td>
                <td className="py-2 pe-3 text-end">
                  <Amount value={r.amount} />
                </td>
              </tr>
            ))}
          </DataTable>
          {report.missing.length > 0 ? (
            <DataTable head={[{ label: t("led.col.date") }, { label: t("rel.cutoff.source") }, { label: t("rel.cutoff.reference") }, { label: t("led.col.amount"), end: true }]}>
              {report.missing.map((m) => (
                <tr key={m.id} className="border-b border-[var(--line)]">
                  <td className="py-2 pe-3">{m.date}</td>
                  <td className="py-2 pe-3">{t(`rel.cutoff.sources.${m.source}`)}</td>
                  <td className="py-2 pe-3">{m.reference ?? ""}</td>
                  <td className="py-2 pe-3 text-end">
                    <Amount value={m.amount} />
                  </td>
                </tr>
              ))}
            </DataTable>
          ) : null}
        </>
      ) : null}
    </Card>
  );
}
