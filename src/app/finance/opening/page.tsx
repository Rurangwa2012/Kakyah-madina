"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { Button, Card } from "@/components/ui";
import { Amount, DataTable, ErrorText, FinanceSection, ScopeFilters, accountName, errorMessage, useLedgerScope } from "@/components/finance/ledgerUi";
import { useI18n } from "@/i18n/I18nProvider";
import { listAccounts, type LedgerAccount, type LedgerBusiness } from "@/services/ledger";
import {
  OPENING_CATEGORIES,
  getOpeningPreview,
  prepareOpening,
  removeOpeningItem,
  saveOpeningItem,
  type OpeningCategory,
  type OpeningPreview,
} from "@/services/ledgerSetup";
import { businessName } from "@/utils/businessName";
import { sarToHalalas } from "@/utils/money";

const CARD_METHODS = ["mada", "visa", "card", "apple_pay", "mobile", "other"];

export default function FinanceOpeningPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.journal.post"]} title={t("rel.open.title")} subtitle={t("rel.open.subtitle")}>
      <Opening />
    </FinanceSection>
  );
}

function Opening() {
  const scope = useLedgerScope();
  const [accounts, setAccounts] = useState<LedgerAccount[]>([]);
  const entity = scope.entity;
  useEffect(() => {
    if (entity) listAccounts(entity.id).then(setAccounts).catch(() => setAccounts([]));
  }, [entity]);
  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} />
      {entity
        ? entity.businesses
            .filter((b) => b.can.includes("finance.journal.post"))
            .map((b) => <Workbook key={b.id} business={b} accounts={accounts} cutoff={entity.ledger_start_date} />)
        : null}
    </div>
  );
}

function Workbook({ business, accounts, cutoff }: { business: LedgerBusiness; accounts: LedgerAccount[]; cutoff: string | null }) {
  const { t, locale } = useI18n();
  const [preview, setPreview] = useState<OpeningPreview | null>(null);
  const [category, setCategory] = useState<OpeningCategory>("bank");
  const [amount, setAmount] = useState("");
  const [vat, setVat] = useState("");
  const [evidence, setEvidence] = useState("");
  const [description, setDescription] = useState("");
  const [method, setMethod] = useState("mada");
  const [reference, setReference] = useState("");
  const [account, setAccount] = useState("");
  const [side, setSide] = useState<"debit" | "credit">("debit");
  const [error, setError] = useState("");
  const key = useRef(crypto.randomUUID());
  const load = useCallback(() => {
    getOpeningPreview(business.id)
      .then((p) => {
        setPreview(p);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, [business.id]);
  useEffect(load, [load]);
  const locked = Boolean(preview?.draft);
  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      setError("");
      load();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const add = () =>
    run(async () => {
      await saveOpeningItem({
        business: business.id,
        category,
        amount_halalas: sarToHalalas(Number(amount)),
        evidence,
        description,
        vat_declared_halalas: category === "customer_advance" ? sarToHalalas(Number(vat) || 0) : 0,
        payment_method: category === "card_settlement_outstanding" ? method : null,
        group_order_id: category === "customer_advance" || category === "customer_debt" ? reference || null : null,
        supplier_id: category === "supplier_balance" ? reference || null : null,
        account_id: category === "other" ? account || null : null,
        side: category === "other" ? side : null,
      });
      setAmount("");
      setVat("");
      setEvidence("");
      setDescription("");
      setReference("");
    });
  return (
    <Card data-testid="opening-workbook">
      <h3 className="font-display text-lg">
        {businessName(business, locale)} · {t("rel.open.cutoff")}: {cutoff ?? t("rel.open.noCutoff")}
      </h3>
      <p className="text-sm text-[var(--muted)]">{t("rel.open.hint")}</p>
      {!locked ? (
        <div className="no-print mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
          <div>
            <label htmlFor={`ob-cat-${business.id}`}>{t("rel.open.category")}</label>
            <select id={`ob-cat-${business.id}`} value={category} onChange={(e) => setCategory(e.target.value as OpeningCategory)}>
              {OPENING_CATEGORIES.map((c) => (
                <option key={c} value={c}>
                  {t(`rel.open.cat.${c}`)}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor={`ob-amount-${business.id}`}>{t("rel.open.amount")}</label>
            <input id={`ob-amount-${business.id}`} inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
          </div>
          <div>
            <label htmlFor={`ob-evidence-${business.id}`}>{t("rel.open.evidence")}</label>
            <input id={`ob-evidence-${business.id}`} value={evidence} onChange={(e) => setEvidence(e.target.value)} placeholder={t("rel.open.evidenceHint")} />
          </div>
          {category === "customer_advance" ? (
            <div>
              <label htmlFor={`ob-vat-${business.id}`}>{t("rel.open.vatDeclared")}</label>
              <input id={`ob-vat-${business.id}`} inputMode="decimal" value={vat} onChange={(e) => setVat(e.target.value)} />
            </div>
          ) : null}
          {category === "card_settlement_outstanding" ? (
            <div>
              <label htmlFor={`ob-method-${business.id}`}>{t("rel.open.method")}</label>
              <select id={`ob-method-${business.id}`} value={method} onChange={(e) => setMethod(e.target.value)}>
                {CARD_METHODS.map((m) => (
                  <option key={m} value={m}>
                    {m}
                  </option>
                ))}
              </select>
            </div>
          ) : null}
          {["customer_advance", "customer_debt", "supplier_balance"].includes(category) ? (
            <div>
              <label htmlFor={`ob-ref-${business.id}`}>{category === "supplier_balance" ? t("rel.open.supplierId") : t("rel.open.orderId")}</label>
              <input id={`ob-ref-${business.id}`} value={reference} onChange={(e) => setReference(e.target.value.trim())} />
            </div>
          ) : null}
          {category === "other" ? (
            <>
              <div>
                <label htmlFor={`ob-acct-${business.id}`}>{t("led.col.account")}</label>
                <select id={`ob-acct-${business.id}`} value={account} onChange={(e) => setAccount(e.target.value)}>
                  <option value="">—</option>
                  {accounts.map((a) => (
                    <option key={a.id} value={a.id}>
                      {a.code} {accountName(a, locale)}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label htmlFor={`ob-side-${business.id}`}>{t("rel.open.side")}</label>
                <select id={`ob-side-${business.id}`} value={side} onChange={(e) => setSide(e.target.value as "debit" | "credit")}>
                  <option value="debit">{t("led.col.debit")}</option>
                  <option value="credit">{t("led.col.credit")}</option>
                </select>
              </div>
            </>
          ) : null}
          <div>
            <label htmlFor={`ob-desc-${business.id}`}>{t("rel.open.description")}</label>
            <input id={`ob-desc-${business.id}`} value={description} onChange={(e) => setDescription(e.target.value)} />
          </div>
          <div className="flex items-end">
            <Button variant="secondary" disabled={!amount || evidence.trim().length < 3} onClick={add}>
              {t("rel.open.add")}
            </Button>
          </div>
        </div>
      ) : (
        <p className="mt-2 text-sm font-semibold text-amber-900">{t("rel.open.locked", { status: t(`led.draftStatus.${preview?.draft?.status ?? "submitted"}`) })}</p>
      )}
      <ErrorText error={error} />
      <h4 className="mt-4 font-semibold">{t("rel.open.items")}</h4>
      <DataTable head={[{ label: t("rel.open.category") }, { label: t("rel.open.evidence") }, { label: t("rel.open.amount"), end: true }, { label: "" }]} testId="opening-items">
        {preview?.items.map((i) => (
          <tr key={i.id} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">{t(`rel.open.cat.${i.category}`)}</td>
            <td className="py-2 pe-3">{i.evidence_reference}</td>
            <td className="py-2 pe-3 text-end">
              <Amount value={i.amount_halalas} />
            </td>
            <td className="py-2 pe-3 text-end">
              {!locked ? (
                <button type="button" className="text-sm text-[var(--spice)]" onClick={() => run(() => removeOpeningItem(i.id))}>
                  {t("led.remove")}
                </button>
              ) : null}
            </td>
          </tr>
        ))}
      </DataTable>
      <h4 className="mt-4 font-semibold">{t("rel.open.preview")}</h4>
      <DataTable head={[{ label: t("led.col.account") }, { label: t("led.col.debit"), end: true }, { label: t("led.col.credit"), end: true }]} testId="opening-preview">
        {preview?.lines.map((l, n) => (
          <tr key={n} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3">{l.code ? `${l.code} ${accountName({ code: l.code, name: l.name, name_ar: l.name_ar, name_ms: l.name_ms }, locale)}` : t("rel.open.noMapping")}</td>
            <td className="py-2 pe-3 text-end">{l.debit ? <Amount value={l.debit} /> : null}</td>
            <td className="py-2 pe-3 text-end">{l.credit ? <Amount value={l.credit} /> : null}</td>
          </tr>
        ))}
        <tr className="font-semibold">
          <td className="py-2 pe-3">{t("led.total")}</td>
          <td className="py-2 pe-3 text-end">
            <Amount value={preview?.total_debit ?? 0} />
          </td>
          <td className="py-2 pe-3 text-end">
            <Amount value={preview?.total_credit ?? 0} />
          </td>
        </tr>
      </DataTable>
      <p className="mt-2 text-xs text-[var(--muted)]">{t("rel.open.equityNote")}</p>
      {!locked ? (
        <Button
          className="no-print mt-3"
          disabled={!cutoff || !preview || preview.items.length === 0 || preview.missing_accounts > 0}
          onClick={() =>
            run(async () => {
              await prepareOpening(business.id, key.current);
              key.current = crypto.randomUUID();
            })
          }
        >
          {t("rel.open.prepare")}
        </Button>
      ) : null}
    </Card>
  );
}
