"use client";

import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { ProtectedPage } from "@/components/ProtectedPage";
import { Button, Card, PageHeader } from "@/components/ui";
import { listenInventory } from "@/services/inventory";
import {
  createPurchase,
  listPurchases,
  listSupplierBalances,
  listSuppliers,
  recordSupplierPayment,
  saveSupplier,
  type Purchase,
  type Supplier,
  type SupplierBalance,
} from "@/services/purchases";
import { formatSar, sarToHalalas } from "@/utils/money";
import { useI18n } from "@/i18n/I18nProvider";
import { PAYMENT_METHODS, type InventoryItem, type PaymentMethod } from "@/types";

export default function PurchasesPage() {
  return (
    <ProtectedPage allow={["owner"]}>
      <PurchasesView />
    </ProtectedPage>
  );
}

interface LineDraft {
  inventory_id: string;
  quantity: string;
  unit_cost: string;
}

const emptyLine: LineDraft = { inventory_id: "", quantity: "1", unit_cost: "0" };

function lineTotalHalalas(line: LineDraft): number {
  return Math.round((Number(line.quantity) || 0) * sarToHalalas(Number(line.unit_cost) || 0));
}

function PurchasesView() {
  const { t } = useI18n();
  const [suppliers, setSuppliers] = useState<Supplier[]>([]);
  const [stock, setStock] = useState<InventoryItem[]>([]);
  const [purchases, setPurchases] = useState<Purchase[]>([]);
  const [balances, setBalances] = useState<SupplierBalance[]>([]);
  const [name, setName] = useState("");
  const [phone, setPhone] = useState("");
  const [supplierId, setSupplierId] = useState("");
  const [lines, setLines] = useState<LineDraft[]>([{ ...emptyLine }]);
  const [vat, setVat] = useState("0");
  const [invoice, setInvoice] = useState("");
  const [paidNow, setPaidNow] = useState("0");
  const [method, setMethod] = useState<PaymentMethod>("bank_transfer");
  const [payInputs, setPayInputs] = useState<Record<string, string>>({});
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const purchaseKey = useRef(crypto.randomUUID());
  const payKey = useRef(crypto.randomUUID());

  const refresh = useCallback(async () => {
    setSuppliers(await listSuppliers());
    setPurchases(await listPurchases());
    setBalances(await listSupplierBalances());
  }, []);

  useEffect(() => {
    void refresh();
    return listenInventory(setStock);
  }, [refresh]);

  const subtotal = lines.reduce((sum, line) => sum + lineTotalHalalas(line), 0);
  const total = subtotal + sarToHalalas(Number(vat) || 0);
  const supplierName = (id: string) => suppliers.find((s) => s.id === id)?.name ?? "";

  async function addSupplier(event: FormEvent) {
    event.preventDefault();
    await saveSupplier({ name, phone, contact: name, notes: "" });
    setName("");
    setPhone("");
    await refresh();
  }

  function updateLine(index: number, patch: Partial<LineDraft>) {
    setLines((current) => current.map((line, i) => (i === index ? { ...line, ...patch } : line)));
  }

  async function receive(event: FormEvent) {
    event.preventDefault();
    setMessage("");
    setBusy(true);
    try {
      await createPurchase({
        supplier_id: supplierId,
        lines: lines.map((line) => ({
          inventory_id: line.inventory_id,
          quantity: Number(line.quantity),
          unit_cost_halalas: sarToHalalas(Number(line.unit_cost)),
        })),
        vat_halalas: sarToHalalas(Number(vat) || 0),
        invoice_reference: invoice,
        paid_halalas: sarToHalalas(Number(paidNow) || 0),
        payment_method: method,
        idempotency_key: purchaseKey.current,
      });
      purchaseKey.current = crypto.randomUUID();
      setLines([{ ...emptyLine }]);
      setVat("0");
      setInvoice("");
      setPaidNow("0");
      setMessage(t("fin.purchase.saved"));
      await refresh();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    } finally {
      setBusy(false);
    }
  }

  async function pay(purchase: Purchase) {
    setMessage("");
    setBusy(true);
    try {
      await recordSupplierPayment({
        purchase_id: purchase.id,
        amount_halalas: sarToHalalas(Number(payInputs[purchase.id] ?? 0)),
        method,
        reference: "",
        idempotency_key: payKey.current,
      });
      payKey.current = crypto.randomUUID();
      setPayInputs({ ...payInputs, [purchase.id]: "" });
      await refresh();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-4">
      <PageHeader title={t("purchases.title")} subtitle={t("purchases.subtitle")} />
      {message ? <p className="text-sm text-[var(--spice)]" data-testid="purchase-message">{message}</p> : null}
      <div className="grid gap-4 lg:grid-cols-[1fr_2fr]">
        <Card>
          <h3 className="font-display text-2xl">{t("purchases.suppliers")}</h3>
          <form onSubmit={addSupplier} className="mt-3 space-y-2">
            <input required placeholder={t("purchases.supplierName")} value={name} onChange={(e) => setName(e.target.value)} />
            <input placeholder={t("purchases.phone")} value={phone} onChange={(e) => setPhone(e.target.value)} />
            <Button type="submit">{t("save")}</Button>
          </form>
          <h4 className="mt-4 font-semibold">{t("fin.purchase.balances")}</h4>
          {balances.map((row) => (
            <p key={row.supplier_id} className="flex justify-between text-sm">
              <span>{row.supplier_name}</span>
              <span>
                {formatSar(row.balance_halalas)} / {formatSar(row.purchases_halalas)}
              </span>
            </p>
          ))}
        </Card>
        <Card>
          <h3 className="font-display text-2xl">{t("purchases.receive")}</h3>
          <p className="text-xs text-[var(--muted)]">{t("fin.purchase.notExpense")}</p>
          <form onSubmit={receive} className="mt-3 space-y-3">
            <select required value={supplierId} onChange={(e) => setSupplierId(e.target.value)}>
              <option value="">{t("purchases.chooseSupplier")}</option>
              {suppliers.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
            <p className="font-semibold">{t("fin.purchase.lines")}</p>
            {lines.map((line, index) => (
              <div key={index} className="grid gap-2 md:grid-cols-[2fr_1fr_1fr_auto]">
                <select required value={line.inventory_id} onChange={(e) => updateLine(index, { inventory_id: e.target.value })}>
                  <option value="">{t("purchases.chooseStock")}</option>
                  {stock.map((item) => (
                    <option key={item.id} value={item.id}>
                      {item.name} ({item.unit})
                    </option>
                  ))}
                </select>
                <input aria-label={t("fin.purchase.quantity")} type="number" min={0.001} step="0.001" required value={line.quantity}
                  onChange={(e) => updateLine(index, { quantity: e.target.value })} />
                <input aria-label={t("fin.purchase.unitCost")} type="number" min={0} step="0.01" required value={line.unit_cost}
                  onChange={(e) => updateLine(index, { unit_cost: e.target.value })} />
                <Button variant="ghost" className="min-h-11 px-4" disabled={lines.length === 1}
                  onClick={() => setLines((current) => current.filter((_, i) => i !== index))}>
                  {t("remove")}
                </Button>
              </div>
            ))}
            <Button variant="ghost" onClick={() => setLines([...lines, { ...emptyLine }])}>
              {t("fin.purchase.addLine")}
            </Button>
            <div className="grid gap-2 md:grid-cols-2">
              <div>
                <label>{t("fin.purchase.vat")}</label>
                <input type="number" min={0} step="0.01" value={vat} onChange={(e) => setVat(e.target.value)} />
              </div>
              <div>
                <label>{t("fin.purchase.invoice")}</label>
                <input value={invoice} onChange={(e) => setInvoice(e.target.value)} />
              </div>
              <div>
                <label>{t("fin.purchase.paidNow")}</label>
                <input type="number" min={0} step="0.01" value={paidNow} onChange={(e) => setPaidNow(e.target.value)} />
              </div>
              <div>
                <label>{t("fin.purchase.method")}</label>
                <select value={method} onChange={(e) => setMethod(e.target.value as PaymentMethod)}>
                  {PAYMENT_METHODS.map((m) => (
                    <option key={m} value={m}>
                      {t(m)}
                    </option>
                  ))}
                </select>
              </div>
            </div>
            <p className="text-sm">
              {t("fin.purchase.subtotal")} {formatSar(subtotal)} · {t("fin.purchase.total")} <b>{formatSar(total)}</b>
            </p>
            <Button type="submit" disabled={busy}>
              {t("fin.purchase.save")}
            </Button>
          </form>
        </Card>
      </div>
      <Card>
        <h3 className="font-display text-2xl">{t("fin.purchase.recent")}</h3>
        <div className="overflow-x-auto">
          <table className="min-w-full text-start text-sm">
            <tbody>
              {purchases.map((row) => (
                <tr key={row.id} className="border-t border-[var(--line)]">
                  <td className="px-2 py-2 font-bold">{row.purchase_number}</td>
                  <td className="px-2 py-2">{row.date_key}</td>
                  <td className="px-2 py-2">{supplierName(row.supplier_id)}</td>
                  <td className="px-2 py-2">{row.invoice_reference}</td>
                  <td className="px-2 py-2">{formatSar(row.total_halalas)}</td>
                  <td className="px-2 py-2">
                    {t("fin.purchase.paid")} {formatSar(row.paid_halalas)} ·{" "}
                    {t(`fin.purchase.statuses.${row.payment_status}`)}
                  </td>
                  <td className="px-2 py-2">
                    {row.paid_halalas < row.total_halalas ? (
                      <div className="flex gap-2">
                        <input className="max-w-28" type="number" min={0.01} step="0.01" placeholder={formatSar(row.total_halalas - row.paid_halalas)}
                          value={payInputs[row.id] ?? ""} onChange={(e) => setPayInputs({ ...payInputs, [row.id]: e.target.value })} />
                        <Button variant="secondary" className="min-h-10 text-sm" disabled={busy || !payInputs[row.id]} onClick={() => void pay(row)}>
                          {t("fin.purchase.pay")}
                        </Button>
                      </div>
                    ) : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Card>
    </div>
  );
}
