"use client";

import { useCallback, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { Amount, DataTable, DateField, ErrorText, FinanceSection, errorMessage } from "@/components/finance/ledgerUi";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  decideDistribution,
  listAgreements,
  listDistributions,
  proposeDistribution,
  saveAgreement,
  type DistributionProposal,
  type InvestorAgreement,
} from "@/services/ledger";
import { businessName } from "@/utils/businessName";
import { sarToHalalas } from "@/utils/money";

export default function InvestorsPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.investor.manage", "finance.distribution.approve"]} title={t("led.inv.title")} subtitle={t("led.inv.subtitle")}>
      <Investors />
    </FinanceSection>
  );
}

function Investors() {
  const { t, locale } = useI18n();
  const { access } = useAccess();
  const [agreements, setAgreements] = useState<InvestorAgreement[]>([]);
  const [proposals, setProposals] = useState<DistributionProposal[]>([]);
  const [error, setError] = useState("");
  const managed = access.businesses.filter((b) => b.permissions.includes("finance.investor.manage") || access.groupPermissions.includes("finance.investor.manage"));
  const load = useCallback(() => {
    Promise.all([listAgreements(), listDistributions()])
      .then(([a, p]) => {
        setAgreements(a);
        setProposals(p);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, []);
  useEffect(load, [load]);
  const nameOf = (id: string) => businessName(access.businesses.find((b) => b.id === id), locale);
  const canApprove = (business: string) =>
    access.groupPermissions.includes("finance.distribution.approve") ||
    Boolean(access.businesses.find((b) => b.id === business)?.permissions.includes("finance.distribution.approve"));

  return (
    <div className="space-y-4">
      <p className="rounded-xl bg-amber-50 px-3 py-2 text-sm text-amber-900">{t("led.inv.rules")}</p>
      <ErrorText error={error} />
      <Card data-testid="investor-agreements">
        <h3 className="font-display text-lg">{t("led.inv.agreements")}</h3>
        <DataTable
          head={[
            { label: t("led.scope.business") },
            { label: t("led.inv.investor") },
            { label: t("led.inv.share"), end: true },
            { label: t("led.inv.capital"), end: true },
            { label: t("led.inv.term") },
            { label: t("led.inv.document") },
            { label: t("led.col.status") },
          ]}
        >
          {agreements.map((a) => (
            <tr key={a.id} className="border-b border-[var(--line)]">
              <td className="py-2 pe-3">{nameOf(a.business_id)}</td>
              <td className="py-2 pe-3">{a.investor_name}</td>
              <td className="py-2 pe-3 text-end tabular-nums">{a.profit_share_basis_points === null ? t("led.inv.notSet") : `${(a.profit_share_basis_points / 100).toFixed(2)}%`}</td>
              <td className="py-2 pe-3 text-end">{a.capital_halalas === null ? t("led.inv.notSet") : <Amount value={a.capital_halalas} />}</td>
              <td className="py-2 pe-3">{[a.starts_on, a.ends_on].filter(Boolean).join(" – ") || t("led.inv.notSet")}</td>
              <td className="py-2 pe-3">{a.document_reference}</td>
              <td className="py-2 pe-3">{t(`led.inv.status.${a.status}`)}</td>
            </tr>
          ))}
        </DataTable>
        {agreements.length === 0 ? <p className="py-3 text-sm text-[var(--muted)]">{t("led.inv.none")}</p> : null}
      </Card>
      {managed.length > 0 ? <AgreementForm businesses={managed} onDone={load} /> : null}
      {managed.length > 0 && agreements.some((a) => a.status === "active") ? (
        <ProposeForm agreements={agreements.filter((a) => a.status === "active")} onDone={load} />
      ) : null}
      <Card data-testid="distribution-proposals">
        <h3 className="font-display text-lg">{t("led.inv.proposals")}</h3>
        <ul className="mt-2 space-y-2">
          {proposals.map((p) => {
            const a = agreements.find((x) => x.id === p.agreement_id);
            const mine = p.proposed_by === access.userId;
            return (
              <li key={p.id} className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-[var(--paper)] px-3 py-2 text-sm">
                <span>
                  {a?.investor_name} · {nameOf(p.business_id)} · <span dir="ltr">{p.period_from} – {p.period_to}</span> · {t("led.inv.base")} <Amount value={p.base_result_halalas} /> ·{" "}
                  <strong>
                    <Amount value={p.amount_halalas} />
                  </strong>{" "}
                  · {t(`led.inv.pstatus.${p.status}`)}
                </span>
                {p.status === "proposed" && canApprove(p.business_id) ? (
                  mine ? (
                    <span className="text-xs font-semibold text-amber-900">{t("led.inv.own")}</span>
                  ) : (
                    <span className="flex gap-2">
                      <Button variant="secondary" onClick={() => decideDistribution(p.id, true, "").then(load, (err) => setError(errorMessage(err)))}>
                        {t("led.approve")}
                      </Button>
                      <Button variant="danger" onClick={() => decideDistribution(p.id, false, "").then(load, (err) => setError(errorMessage(err)))}>
                        {t("led.reject")}
                      </Button>
                    </span>
                  )
                ) : null}
              </li>
            );
          })}
        </ul>
        {proposals.length === 0 ? <p className="py-3 text-sm text-[var(--muted)]">{t("led.inv.noProposals")}</p> : null}
      </Card>
    </div>
  );
}

function AgreementForm({ businesses, onDone }: { businesses: Array<{ id: string; name: string; name_ar?: string | null; name_ms?: string | null }>; onDone: () => void }) {
  const { t, locale } = useI18n();
  const [form, setForm] = useState({ business: businesses[0]?.id ?? "", name: "", share: "", capital: "", starts: "", ends: "", document: "", notes: "" });
  const [error, setError] = useState("");
  const save = async () => {
    try {
      await saveAgreement({
        business_id: form.business,
        investor_name: form.name,
        profit_share_basis_points: form.share.trim() === "" ? null : Math.round(Number(form.share) * 100),
        capital_halalas: form.capital.trim() === "" ? null : sarToHalalas(Number(form.capital)),
        starts_on: form.starts || null,
        ends_on: form.ends || null,
        document_reference: form.document,
        status: "active",
        notes: form.notes,
      });
      setForm({ ...form, name: "", share: "", capital: "", starts: "", ends: "", document: "", notes: "" });
      setError("");
      onDone();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card>
      <h3 className="font-display text-lg">{t("led.inv.add")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.inv.addHint")}</p>
      <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <div>
          <label htmlFor="inv-business">{t("led.scope.business")}</label>
          <select id="inv-business" value={form.business} onChange={(e) => setForm({ ...form, business: e.target.value })}>
            {businesses.map((b) => (
              <option key={b.id} value={b.id}>
                {businessName(b, locale)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="inv-name">{t("led.inv.investor")}</label>
          <input id="inv-name" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        </div>
        <div>
          <label htmlFor="inv-share">{t("led.inv.sharePct")}</label>
          <input id="inv-share" inputMode="decimal" value={form.share} onChange={(e) => setForm({ ...form, share: e.target.value })} />
        </div>
        <div>
          <label htmlFor="inv-capital">{t("led.inv.capitalSar")}</label>
          <input id="inv-capital" inputMode="decimal" value={form.capital} onChange={(e) => setForm({ ...form, capital: e.target.value })} />
        </div>
        <DateField id="inv-start" label={t("led.inv.starts")} value={form.starts} onChange={(v) => setForm({ ...form, starts: v })} />
        <DateField id="inv-end" label={t("led.inv.ends")} value={form.ends} onChange={(v) => setForm({ ...form, ends: v })} />
        <div>
          <label htmlFor="inv-doc">{t("led.inv.document")}</label>
          <input id="inv-doc" value={form.document} onChange={(e) => setForm({ ...form, document: e.target.value })} />
        </div>
        <div>
          <label htmlFor="inv-notes">{t("led.inv.notes")}</label>
          <input id="inv-notes" value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} />
        </div>
      </div>
      <Button className="mt-3" variant="ghost" disabled={form.name.trim().length < 2 || form.document.trim().length < 2} onClick={save}>
        {t("led.inv.save")}
      </Button>
      <ErrorText error={error} />
    </Card>
  );
}

function ProposeForm({ agreements, onDone }: { agreements: InvestorAgreement[]; onDone: () => void }) {
  const { t } = useI18n();
  const [agreement, setAgreement] = useState(agreements[0]?.id ?? "");
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [amount, setAmount] = useState("");
  const [error, setError] = useState("");
  const propose = async () => {
    try {
      await proposeDistribution(agreement, from, to, amount.trim() === "" ? null : sarToHalalas(Number(amount)));
      setError("");
      setAmount("");
      onDone();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card>
      <h3 className="font-display text-lg">{t("led.inv.propose")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.inv.proposeHint")}</p>
      <div className="mt-3 flex flex-wrap items-end gap-3">
        <div className="min-w-56">
          <label htmlFor="dist-agreement">{t("led.inv.investor")}</label>
          <select id="dist-agreement" value={agreement} onChange={(e) => setAgreement(e.target.value)}>
            {agreements.map((a) => (
              <option key={a.id} value={a.id}>
                {a.investor_name}
              </option>
            ))}
          </select>
        </div>
        <DateField id="dist-from" label={t("led.scope.from")} value={from} onChange={setFrom} />
        <DateField id="dist-to" label={t("led.scope.to")} value={to} onChange={setTo} />
        <div>
          <label htmlFor="dist-amount">{t("led.inv.manualAmount")}</label>
          <input id="dist-amount" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
        </div>
        <Button variant="ghost" disabled={!agreement || !from || !to} onClick={propose}>
          {t("led.inv.proposeButton")}
        </Button>
      </div>
      <ErrorText error={error} />
    </Card>
  );
}
