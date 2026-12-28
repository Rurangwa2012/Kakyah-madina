"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { Button, Card } from "@/components/ui";
import { Amount, DataTable, DateField, ErrorText, FinanceSection, ScopeFilters, accountName, errorMessage, todayKey, useLedgerScope } from "@/components/finance/ledgerUi";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { listAccounts, type LedgerAccount, type LedgerBusiness } from "@/services/ledger";
import {
  OWNER_KINDS,
  decideOwnerTransaction,
  listOwnerTransactions,
  recordOwnerTransaction,
  type OwnerKind,
  type OwnerTransaction,
} from "@/services/ledgerSetup";
import { EXPENSE_CATEGORIES } from "@/types";
import { businessName } from "@/utils/businessName";
import { sarToHalalas } from "@/utils/money";

export default function FinanceOwnersPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.journal.post", "finance.adjustment.approve"]} title={t("rel.owner.title")} subtitle={t("rel.owner.subtitle")}>
      <Owners />
    </FinanceSection>
  );
}

function Owners() {
  const scope = useLedgerScope();
  const [accounts, setAccounts] = useState<LedgerAccount[]>([]);
  const entity = scope.entity;
  useEffect(() => {
    if (entity) listAccounts(entity.id).then(setAccounts).catch(() => setAccounts([]));
  }, [entity]);
  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} />
      {entity?.businesses
        .filter((b) => b.can.includes("finance.journal.post") || b.can.includes("finance.adjustment.approve"))
        .map((b) => <OwnerBook key={b.id} business={b} accounts={accounts.filter((a) => ["expense", "equity", "liability"].includes(a.class))} />)}
    </div>
  );
}

function OwnerBook({ business, accounts }: { business: LedgerBusiness; accounts: LedgerAccount[] }) {
  const { t, locale } = useI18n();
  const { access } = useAccess();
  const [rows, setRows] = useState<OwnerTransaction[]>([]);
  const [kind, setKind] = useState<OwnerKind>("capital_contribution");
  const [owner, setOwner] = useState("");
  const [amount, setAmount] = useState("");
  const [money, setMoney] = useState<"safe" | "bank">("bank");
  const [date, setDate] = useState(todayKey());
  const [description, setDescription] = useState("");
  const [evidence, setEvidence] = useState("");
  const [category, setCategory] = useState<string>(EXPENSE_CATEGORIES[0]);
  const [vat, setVat] = useState("");
  const [invoice, setInvoice] = useState("");
  const [account, setAccount] = useState("");
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [error, setError] = useState("");
  const key = useRef(crypto.randomUUID());
  const canRecord = business.can.includes("finance.journal.post");
  const canApprove = business.can.includes("finance.adjustment.approve");
  const load = useCallback(() => {
    listOwnerTransactions(business.id)
      .then((r) => {
        setRows(r);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [business.id]);
  useEffect(load, [load]);
  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      setError("");
      load();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const save = () =>
    run(async () => {
      await recordOwnerTransaction({
        business: business.id,
        kind,
        owner_name: owner,
        amount_halalas: sarToHalalas(Number(amount)),
        money_account: money,
        occurred_on: date,
        description,
        evidence,
        expense_category: kind === "reimbursement" ? category : null,
        vat_halalas: kind === "reimbursement" ? sarToHalalas(Number(vat) || 0) : 0,
        tax_invoice_ref: kind === "reimbursement" ? invoice : "",
        account_id: kind === "other_payment" ? account : null,
        idempotency_key: key.current,
      });
      key.current = crypto.randomUUID();
      setAmount("");
      setDescription("");
      setEvidence("");
      setVat("");
      setInvoice("");
    });
  return (
    <Card data-testid="owner-transactions">
      <h3 className="font-display text-lg">{businessName(business, locale)}</h3>
      <p className="text-sm text-[var(--muted)]">{t("rel.owner.hint")}</p>
      {canRecord ? (
        <div className="no-print mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
          <div>
            <label htmlFor={`ot-kind-${business.id}`}>{t("rel.owner.kind")}</label>
            <select id={`ot-kind-${business.id}`} value={kind} onChange={(e) => setKind(e.target.value as OwnerKind)}>
              {OWNER_KINDS.map((k) => (
                <option key={k} value={k}>
                  {t(`rel.owner.kinds.${k}`)}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor={`ot-owner-${business.id}`}>{t("rel.owner.owner")}</label>
            <input id={`ot-owner-${business.id}`} value={owner} onChange={(e) => setOwner(e.target.value)} />
          </div>
          <div>
            <label htmlFor={`ot-amount-${business.id}`}>{t("led.col.amount")}</label>
            <input id={`ot-amount-${business.id}`} inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
          </div>
          <div>
            <label htmlFor={`ot-money-${business.id}`}>{t("rel.owner.money")}</label>
            <select id={`ot-money-${business.id}`} value={money} onChange={(e) => setMoney(e.target.value as "safe" | "bank")}>
              <option value="bank">{t("rel.owner.bank")}</option>
              <option value="safe">{t("rel.owner.safe")}</option>
            </select>
          </div>
          <DateField id={`ot-date-${business.id}`} label={t("led.col.date")} value={date} onChange={setDate} />
          <div>
            <label htmlFor={`ot-desc-${business.id}`}>{t("rel.open.description")}</label>
            <input id={`ot-desc-${business.id}`} value={description} onChange={(e) => setDescription(e.target.value)} />
          </div>
          <div>
            <label htmlFor={`ot-evidence-${business.id}`}>{t("rel.open.evidence")}</label>
            <input id={`ot-evidence-${business.id}`} value={evidence} onChange={(e) => setEvidence(e.target.value)} placeholder={t("rel.open.evidenceHint")} />
          </div>
          {kind === "reimbursement" ? (
            <>
              <div>
                <label htmlFor={`ot-cat-${business.id}`}>{t("rel.owner.category")}</label>
                <select id={`ot-cat-${business.id}`} value={category} onChange={(e) => setCategory(e.target.value)}>
                  {EXPENSE_CATEGORIES.map((c) => (
                    <option key={c} value={c}>
                      {t(`expenseCats.${c}`)}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label htmlFor={`ot-vat-${business.id}`}>{t("led.exp.vat")}</label>
                <input id={`ot-vat-${business.id}`} inputMode="decimal" value={vat} onChange={(e) => setVat(e.target.value)} />
              </div>
              <div>
                <label htmlFor={`ot-inv-${business.id}`}>{t("led.exp.invoice")}</label>
                <input id={`ot-inv-${business.id}`} value={invoice} onChange={(e) => setInvoice(e.target.value)} />
              </div>
            </>
          ) : null}
          {kind === "other_payment" ? (
            <div>
              <label htmlFor={`ot-acct-${business.id}`}>{t("led.col.account")}</label>
              <select id={`ot-acct-${business.id}`} value={account} onChange={(e) => setAccount(e.target.value)}>
                <option value="">—</option>
                {accounts.map((a) => (
                  <option key={a.id} value={a.id}>
                    {a.code} {accountName(a, locale)}
                  </option>
                ))}
              </select>
            </div>
          ) : null}
          <div className="flex items-end">
            <Button variant="secondary" disabled={!amount || owner.trim().length < 2 || evidence.trim().length < 3 || description.trim().length < 3} onClick={save}>
              {t("rel.owner.record")}
            </Button>
          </div>
        </div>
      ) : null}
      <ErrorText error={error} />
      <DataTable
        head={[{ label: t("led.col.date") }, { label: t("rel.owner.kind") }, { label: t("rel.owner.owner") }, { label: t("rel.open.evidence") }, { label: t("led.col.amount"), end: true }, { label: t("rel.owner.status") }, { label: "" }]}
        testId="owner-transaction-list"
      >
        {rows.map((r) => (
          <tr key={r.id} className="border-b border-[var(--line)]" data-status={r.status}>
            <td className="py-2 pe-3">{r.occurred_on}</td>
            <td className="py-2 pe-3">{t(`rel.owner.kinds.${r.kind}`)}</td>
            <td className="py-2 pe-3">{r.owner_name}</td>
            <td className="py-2 pe-3">{r.evidence_reference}</td>
            <td className="py-2 pe-3 text-end">
              <Amount value={r.amount_halalas} />
            </td>
            <td className="py-2 pe-3">{t(`rel.owner.statuses.${r.status}`)}</td>
            <td className="py-2 pe-3">
              {r.status === "pending" && canApprove && r.recorded_by !== access.userId ? (
                <div className="no-print flex flex-wrap gap-1">
                  <input
                    aria-label={t("led.journals.note")}
                    className="w-32"
                    value={notes[r.id] ?? ""}
                    onChange={(e) => setNotes({ ...notes, [r.id]: e.target.value })}
                  />
                  <Button variant="secondary" onClick={() => run(() => decideOwnerTransaction(r.id, true, notes[r.id] ?? ""))}>
                    {t("led.approve")}
                  </Button>
                  <Button variant="danger" disabled={(notes[r.id] ?? "").trim().length < 3} onClick={() => run(() => decideOwnerTransaction(r.id, false, notes[r.id] ?? ""))}>
                    {t("led.reject")}
                  </Button>
                </div>
              ) : r.status === "pending" && r.recorded_by === access.userId ? (
                <span className="text-xs text-amber-900">{t("rel.owner.own")}</span>
              ) : null}
            </td>
          </tr>
        ))}
      </DataTable>
    </Card>
  );
}
