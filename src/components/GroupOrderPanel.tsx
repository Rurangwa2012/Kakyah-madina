"use client";

import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { Button, Card } from "@/components/ui";
import { RefundForm, RefundList, reservedRefunds } from "@/components/RefundPanel";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  cancelGroupOrder,
  completeGroupOrder,
  listGroupPayments,
  recordGroupPayment,
  recordSecurityDeposit,
  returnSecurityDeposit,
} from "@/services/orders";
import { formatDateTime } from "@/utils/date";
import { formatSar, sarToHalalas } from "@/utils/money";
import { PAYMENT_METHODS, type GroupOrder, type PaymentMethod, type PaymentRecord, type Refund } from "@/types";

/** Payments, completion, cancellation and refunds for one group order. */
export function GroupOrderPanel({
  order,
  refunds,
  onClose,
}: {
  order: GroupOrder;
  refunds: Refund[];
  onClose: () => void;
}) {
  const { can } = useAccess();
  const { t } = useI18n();
  const [payments, setPayments] = useState<PaymentRecord[]>([]);
  const [amount, setAmount] = useState((order.balance_halalas / 100).toFixed(2));
  const [method, setMethod] = useState<PaymentMethod>("cash");
  const [reference, setReference] = useState("");
  const [cancelReason, setCancelReason] = useState("");
  const [showRefund, setShowRefund] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const key = useRef(crypto.randomUUID());
  const orderRefunds = refunds.filter((row) => row.group_order_id === order.id);
  const refundable = Math.max(order.paid_halalas - reservedRefunds(orderRefunds, () => true), 0);
  const canCancel = order.status === "pending" && (order.paid_halalas === 0 || can("restaurant", "restaurant.refund.approve"));

  const loadPayments = useCallback(() => {
    void listGroupPayments(order.id).then(setPayments);
  }, [order.id]);

  useEffect(() => {
    loadPayments();
  }, [loadPayments, order.paid_halalas, order.refunded_halalas]);

  async function run(action: () => Promise<void>) {
    setBusy(true);
    setMessage("");
    try {
      await action();
      loadPayments();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    } finally {
      setBusy(false);
    }
  }

  function addPayment(event: FormEvent) {
    event.preventDefault();
    void run(async () => {
      await recordGroupPayment({
        order,
        amount_halalas: sarToHalalas(Number(amount)),
        method,
        reference,
        idempotency_key: key.current,
      });
      key.current = crypto.randomUUID();
      setReference("");
    });
  }

  return (
    <Card className="mt-4">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <h3 className="font-display text-2xl">
            {order.order_number} · {order.group_name}
          </h3>
          <p className="text-sm" data-testid="group-balance">
            {t("total")} {formatSar(order.total_halalas)} · {t("fin.group.paid")} {formatSar(order.paid_halalas)} ·{" "}
            {t("fin.group.refunded")} {formatSar(order.refunded_halalas)} · {t("fin.group.balance")}{" "}
            {formatSar(order.balance_halalas)} · {t(`fin.group.statuses.${order.payment_status}`)}
          </p>
          {order.cancel_reason ? <p className="text-sm text-[var(--spice)]">{order.cancel_reason}</p> : null}
        </div>
        <Button variant="ghost" className="min-h-10 text-sm" onClick={onClose}>
          {t("cancel")}
        </Button>
      </div>
      {message ? <p className="mt-2 text-sm text-red-700">{message}</p> : null}

      <h4 className="mt-3 font-semibold">{t("fin.group.payments")}</h4>
      <table className="mt-1 min-w-full text-start text-sm" data-testid="group-payments">
        <tbody>
          {payments.map((row) => (
            <tr key={row.id} className="border-t border-[var(--line)]">
              <td className="py-1">{formatDateTime(row.created_at)}</td>
              <td className="py-1">{row.direction === "out" ? "−" : ""}{formatSar(row.amount_halalas)}</td>
              <td className="py-1">
                {t(row.payment_method)}
                {row.kind === "security_deposit" ? <span className="ms-1 rounded bg-[var(--paper)] px-1.5 text-xs">{t("led.deposit.badge")}</span> : null}
              </td>
              <td className="py-1">{row.transaction_reference}</td>
              <td className="py-1">{row.recorded_by_name}</td>
            </tr>
          ))}
        </tbody>
      </table>

      {order.status !== "cancelled" && order.balance_halalas > 0 && order.refunded_halalas === 0 ? (
        <form onSubmit={addPayment} className="mt-3 grid gap-2 md:grid-cols-4">
          <div>
            <label>{t("fin.group.amount")}</label>
            <input name="group-payment-amount" type="number" min={0.01} step="0.01" required value={amount} onChange={(e) => setAmount(e.target.value)} />
          </div>
          <div>
            <label>{t("fin.purchase.method")}</label>
            <select name="group-payment-method" value={method} onChange={(e) => setMethod(e.target.value as PaymentMethod)}>
              {PAYMENT_METHODS.map((m) => (
                <option key={m} value={m}>
                  {t(m)}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label>{t("fin.group.reference")}</label>
            <input value={reference} onChange={(e) => setReference(e.target.value)} />
          </div>
          <div className="flex items-end">
            <Button type="submit" disabled={busy}>
              {t("fin.group.addPayment")}
            </Button>
          </div>
        </form>
      ) : null}

      <div className="mt-3 flex flex-wrap items-end gap-2">
        {order.status === "pending" ? (
          <Button variant="secondary" disabled={busy} onClick={() => void run(() => completeGroupOrder(order))}>
            {t("fin.group.complete")}
          </Button>
        ) : null}
        {canCancel ? (
          <>
            <input
              className="max-w-60"
              placeholder={t("fin.group.cancelReason")}
              value={cancelReason}
              onChange={(e) => setCancelReason(e.target.value)}
            />
            <Button variant="danger" disabled={busy || !cancelReason.trim()} onClick={() => void run(() => cancelGroupOrder(order, cancelReason))}>
              {t("fin.group.cancel")}
            </Button>
          </>
        ) : null}
        {refundable > 0 ? (
          <Button variant="ghost" onClick={() => setShowRefund(!showRefund)}>
            {t("fin.refund.request")}
          </Button>
        ) : null}
      </div>
      {showRefund && refundable > 0 ? (
        <div className="mt-3">
          <RefundForm
            target={{
              groupOrderId: order.id,
              orderNumber: order.order_number,
              refundableHalalas: refundable,
              defaultMethod: payments.find((row) => row.direction === "in")?.payment_method ?? "cash",
            }}
            onDone={(text) => {
              setMessage(text);
              setShowRefund(false);
            }}
          />
        </div>
      ) : null}
      <SecurityDeposit order={order} busy={busy} run={run} canReturn={can("restaurant", "restaurant.refund.approve")} />
      <RefundList refunds={orderRefunds} />
    </Card>
  );
}

/** Refundable security deposit: kept apart from payments for the food (no VAT, no revenue). */
function SecurityDeposit({
  order,
  busy,
  run,
  canReturn,
}: {
  order: GroupOrder;
  busy: boolean;
  run: (action: () => Promise<void>) => Promise<void>;
  canReturn: boolean;
}) {
  const { t } = useI18n();
  const held = order.security_deposit_held_halalas ?? 0;
  const [amount, setAmount] = useState("");
  const [method, setMethod] = useState<PaymentMethod>("cash");
  const [text, setText] = useState("");
  const key = useRef(crypto.randomUUID());
  if (order.status === "cancelled" && held === 0) return null;
  const submit = (giveBack: boolean) =>
    void run(async () => {
      const value = sarToHalalas(Number(amount));
      if (giveBack) await returnSecurityDeposit(order, value, method, text, key.current);
      else await recordSecurityDeposit(order, value, method, text, key.current);
      key.current = crypto.randomUUID();
      setAmount("");
      setText("");
    });
  return (
    <div className="mt-4 rounded-xl bg-[var(--paper)] p-3" data-testid="security-deposit">
      <h4 className="font-semibold">{t("led.deposit.title")}</h4>
      <p className="text-sm">
        {t("led.deposit.held")}: {formatSar(held)}
      </p>
      <p className="text-xs text-[var(--muted)]">{t("led.deposit.hint")}</p>
      <div className="mt-2 grid gap-2 md:grid-cols-4">
        <input aria-label={t("fin.group.amount")} placeholder={t("fin.group.amount")} type="number" min={0.01} step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} />
        <select aria-label={t("fin.purchase.method")} value={method} onChange={(e) => setMethod(e.target.value as PaymentMethod)}>
          {PAYMENT_METHODS.map((m) => (
            <option key={m} value={m}>
              {t(m)}
            </option>
          ))}
        </select>
        <input aria-label={t("led.deposit.note")} placeholder={t("led.deposit.note")} value={text} onChange={(e) => setText(e.target.value)} />
        <div className="flex gap-2">
          {order.status !== "cancelled" ? (
            <Button variant="ghost" disabled={busy || !(Number(amount) > 0)} onClick={() => submit(false)}>
              {t("led.deposit.take")}
            </Button>
          ) : null}
          {canReturn && held > 0 ? (
            <Button variant="ghost" disabled={busy || !(Number(amount) > 0) || text.trim().length < 3} onClick={() => submit(true)}>
              {t("led.deposit.return")}
            </Button>
          ) : null}
        </div>
      </div>
    </div>
  );
}
