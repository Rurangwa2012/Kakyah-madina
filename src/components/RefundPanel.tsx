"use client";

import { FormEvent, useRef, useState } from "react";
import { Button, Card } from "@/components/ui";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { getSettings } from "@/services/catalog";
import { creditNoteHtml } from "@/services/printer";
import { issueReceipt } from "@/services/receipts";
import {
  approveRefund,
  confirmRefundSettlement,
  rejectRefund,
  requestRefund,
} from "@/services/refunds";
import { formatDateTime } from "@/utils/date";
import { formatSar, sarToHalalas } from "@/utils/money";
import { PAYMENT_METHODS, REFUND_REASONS, type PaymentMethod, type Refund, type RefundReason } from "@/types";

export interface RefundTarget {
  orderId?: string;
  groupOrderId?: string;
  orderNumber: string;
  refundableHalalas: number;
  defaultMethod: PaymentMethod;
}

/** Sum of pending and approved refunds for one order: what is already reserved. */
export function reservedRefunds(refunds: Refund[], match: (row: Refund) => boolean): number {
  return refunds
    .filter((row) => match(row) && (row.status === "pending" || row.status === "approved"))
    .reduce((sum, row) => sum + row.amount_halalas, 0);
}

/** Request form. Cashier requests wait for the owner; the owner's request is approved at once. */
export function RefundForm({ target, onDone }: { target: RefundTarget; onDone: (message: string) => void }) {
  const { can } = useAccess();
  const { t } = useI18n();
  const isOwner = can("restaurant", "restaurant.refund.approve");
  const [amount, setAmount] = useState((target.refundableHalalas / 100).toFixed(2));
  const [method, setMethod] = useState<PaymentMethod>(target.defaultMethod);
  const [reason, setReason] = useState<RefundReason>("quality");
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const key = useRef(crypto.randomUUID());

  async function submit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      await requestRefund({
        orderId: target.orderId,
        groupOrderId: target.groupOrderId,
        amountHalalas: sarToHalalas(Number(amount)),
        reason,
        note,
        method,
        idempotencyKey: key.current,
      });
      key.current = crypto.randomUUID();
      onDone(isOwner ? t("fin.refund.done") : t("fin.refund.sent"));
    } catch (err) {
      setError(err instanceof Error ? err.message : t("somethingWrong"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="grid gap-2 rounded-xl bg-[var(--paper)] p-3 md:grid-cols-2" data-testid="refund-form">
      <p className="md:col-span-2 text-sm font-semibold">
        {t("fin.refund.request")} · {target.orderNumber} ·{" "}
        {t("fin.refund.refundable", { amount: formatSar(target.refundableHalalas) })}
      </p>
      <div>
        <label>{t("fin.refund.amount")}</label>
        <input name="refund-amount" type="number" min={0.01} step="0.01" required value={amount} onChange={(e) => setAmount(e.target.value)} />
      </div>
      <div>
        <label>{t("fin.refund.method")}</label>
        <select name="refund-method" value={method} onChange={(e) => setMethod(e.target.value as PaymentMethod)}>
          {PAYMENT_METHODS.map((m) => (
            <option key={m} value={m}>
              {t(m)}
            </option>
          ))}
        </select>
      </div>
      <div>
        <label>{t("fin.refund.reason")}</label>
        <select name="refund-reason" value={reason} onChange={(e) => setReason(e.target.value as RefundReason)}>
          {REFUND_REASONS.map((r) => (
            <option key={r} value={r}>
              {t(`fin.refund.reasons.${r}`)}
            </option>
          ))}
        </select>
      </div>
      <div>
        <label>{t("fin.refund.note")}</label>
        <input name="refund-note" required value={note} onChange={(e) => setNote(e.target.value)} />
      </div>
      <div className="md:col-span-2">
        <Button type="submit" disabled={busy}>
          {isOwner ? t("fin.refund.ownerSend") : t("fin.refund.send")}
        </Button>
      </div>
      {error ? <p className="md:col-span-2 text-sm text-red-700">{error}</p> : null}
    </form>
  );
}

/** Refund history with owner approval/rejection, payout confirmation and credit notes. */
export function RefundList({ refunds }: { refunds: Refund[] }) {
  const { can } = useAccess();
  const { t } = useI18n();
  const isOwner = can("restaurant", "restaurant.refund.approve");
  const canPayOut = can("restaurant", "restaurant.refund.payout");
  const [busyId, setBusyId] = useState("");
  const [inputs, setInputs] = useState<Record<string, string>>({});
  const [error, setError] = useState("");

  async function run(id: string, action: () => Promise<void>) {
    setBusyId(id);
    setError("");
    try {
      await action();
      setInputs((current) => ({ ...current, [id]: "" }));
    } catch (err) {
      setError(err instanceof Error ? err.message : t("somethingWrong"));
    } finally {
      setBusyId("");
    }
  }

  async function printCreditNote(row: Refund) {
    const settings = await getSettings();
    const html = creditNoteHtml({
      refund_number: row.refund_number,
      order_number: row.order_number,
      amount_halalas: row.amount_halalas,
      vat_amount_halalas: row.vat_amount_halalas,
      ex_vat_halalas: row.ex_vat_halalas,
      revenue_reversal: row.revenue_reversal,
      payment_method: t(row.payment_method),
      reason: `${t(`fin.refund.reasons.${row.reason_code}`)} – ${row.reason_note}`,
      approved_at: row.approved_at ?? row.created_at,
      settings,
    });
    await issueReceipt(html, row.refund_number, { print: true, kind: "refund" });
  }

  if (refunds.length === 0) return null;
  return (
    <Card className="mt-4">
      <h3 className="font-display text-2xl">{t("fin.refund.history")}</h3>
      {error ? <p className="text-sm text-red-700">{error}</p> : null}
      <div className="mt-2 overflow-x-auto">
        <table className="min-w-full text-start text-sm" data-testid="refund-list">
          <thead>
            <tr>
              {[t("fin.refund.number"), t("fin.refund.order"), t("total"), t("fin.refund.method"), t("fin.refund.reason"),
                t("fin.refund.by"), t("fin.refund.status"), t("fin.refund.payout"), ""].map((h, i) => (
                <th key={i} className="px-2 py-2">{h}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {refunds.map((row) => {
              const value = inputs[row.id] ?? "";
              const busy = busyId === row.id;
              return (
                <tr key={row.id} className="border-t border-[var(--line)] align-top" data-refund={row.refund_number}>
                  <td className="px-2 py-2 font-bold">{row.refund_number}</td>
                  <td className="px-2 py-2">{row.order_number}</td>
                  <td className="px-2 py-2">
                    {formatSar(row.amount_halalas)}
                    {!row.revenue_reversal ? <span className="block text-xs">{t("fin.refund.depositReturn")}</span> : null}
                  </td>
                  <td className="px-2 py-2">{t(row.payment_method)}</td>
                  <td className="px-2 py-2">
                    {t(`fin.refund.reasons.${row.reason_code}`)}
                    <span className="block text-xs text-[var(--muted)]">{row.reason_note}</span>
                  </td>
                  <td className="px-2 py-2">
                    {row.requested_by_name}
                    <span className="block text-xs text-[var(--muted)]">{formatDateTime(row.created_at)}</span>
                  </td>
                  <td className="px-2 py-2">
                    {t(`fin.refund.${row.status}`)}
                    {row.rejection_reason ? <span className="block text-xs">{row.rejection_reason}</span> : null}
                  </td>
                  <td className="px-2 py-2">
                    {t(`fin.refund.settlement.${row.settlement_status}`)}
                    {row.settlement_reference ? <span className="block text-xs">{row.settlement_reference}</span> : null}
                  </td>
                  <td className="px-2 py-2">
                    <div className="flex flex-wrap items-center gap-2">
                      {row.status === "pending" && isOwner ? (
                        <>
                          <Button className="min-h-10 text-sm" disabled={busy} onClick={() => void run(row.id, () => approveRefund(row.id))}>
                            {t("fin.refund.approve")}
                          </Button>
                          <input
                            className="max-w-40"
                            placeholder={t("fin.refund.rejectReason")}
                            value={value}
                            onChange={(e) => setInputs({ ...inputs, [row.id]: e.target.value })}
                          />
                          <Button variant="danger" className="min-h-10 text-sm" disabled={busy || !value.trim()}
                            onClick={() => void run(row.id, () => rejectRefund(row.id, value))}>
                            {t("fin.refund.reject")}
                          </Button>
                        </>
                      ) : null}
                      {canPayOut && row.status === "approved" && (row.settlement_status === "awaiting_payout" || row.settlement_status === "pending_confirmation") ? (
                        <>
                          {row.payment_method !== "cash" ? (
                            <input
                              className="max-w-40"
                              placeholder={t("fin.refund.reference")}
                              value={value}
                              onChange={(e) => setInputs({ ...inputs, [row.id]: e.target.value })}
                            />
                          ) : null}
                          <Button variant="secondary" className="min-h-10 text-sm"
                            disabled={busy || (row.payment_method !== "cash" && !value.trim())}
                            onClick={() => void run(row.id, () => confirmRefundSettlement(row.id, value))}>
                            {t("fin.refund.confirm")}
                          </Button>
                        </>
                      ) : null}
                      {row.status === "approved" ? (
                        <Button variant="ghost" className="min-h-10 text-sm" disabled={busy} onClick={() => void run(row.id, () => printCreditNote(row))}>
                          {t("fin.refund.creditNote")}
                        </Button>
                      ) : null}
                    </div>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </Card>
  );
}
