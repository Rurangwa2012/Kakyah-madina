"use client";

import { useEffect, useState } from "react";
import { ProtectedPage } from "@/components/ProtectedPage";
import { Button, EmptyState, PageHeader } from "@/components/ui";
import { useAuth } from "@/hooks/useAuth";
import { RefundForm, RefundList, reservedRefunds } from "@/components/RefundPanel";
import { listenRecentOrders, listenTodayOrders } from "@/services/orders";
import { listenRefunds } from "@/services/refunds";
import { getSettings } from "@/services/catalog";
import { studentReceiptHtml } from "@/services/printer";
import { issueReceipt } from "@/services/receipts";
import { writeAuditLog } from "@/lib/firestore";
import { formatDateTime } from "@/utils/date";
import { formatSar } from "@/utils/money";
import { useI18n } from "@/i18n/I18nProvider";
import type { Refund, StudentOrder } from "@/types";

export default function OrdersPage() {
  return (
    <ProtectedPage allow={["owner", "cashier"]}>
      <OrdersView />
    </ProtectedPage>
  );
}

function OrdersView() {
  const { profile } = useAuth();
  const { t } = useI18n();
  const [orders, setOrders] = useState<StudentOrder[]>([]);
  const [busyId, setBusyId] = useState("");
  const [refunds, setRefunds] = useState<Refund[]>([]);
  const [refunding, setRefunding] = useState<StudentOrder | null>(null);
  const [notice, setNotice] = useState("");
  const isOwner = profile?.role === "owner";

  useEffect(() => {
    return isOwner ? listenRecentOrders(setOrders) : listenTodayOrders(setOrders);
  }, [isOwner]);
  useEffect(() => listenRefunds(setRefunds), []);

  function refundable(order: StudentOrder): number {
    return Math.max(order.total_halalas - reservedRefunds(refunds, (row) => row.original_order_id === order.id), 0);
  }

  async function reprint(order: StudentOrder) {
    if (!profile) return;
    setBusyId(order.id);
    try {
      const settings = await getSettings();
      await issueReceipt(studentReceiptHtml(order, settings), order.order_number, { print: true, kind: "student" });
      await writeAuditLog({
        action: "RECEIPT_REPRINTED",
        message: `${profile.name} reprinted ${order.order_number}`,
        actor_id: profile.id,
        actor_name: profile.name,
        actor_role: profile.role,
      });
    } finally {
      setBusyId("");
    }
  }

  async function saveReceipt(order: StudentOrder) {
    setBusyId(order.id);
    try {
      const settings = await getSettings();
      await issueReceipt(studentReceiptHtml(order, settings), order.order_number, { print: false, kind: "student" });
    } finally {
      setBusyId("");
    }
  }

  return (
    <div>
      <PageHeader
        title={isOwner ? t("orders.title") : t("orders.todayTitle")}
        subtitle={t("orders.subtitle")}
      />
      {notice ? <p className="mb-3 text-sm text-[var(--leaf)]">{notice}</p> : null}
      {refunding ? (
        <div className="mb-4">
          <RefundForm
            target={{
              orderId: refunding.id,
              orderNumber: refunding.order_number,
              refundableHalalas: refundable(refunding),
              defaultMethod: refunding.payment_method,
            }}
            onDone={(message) => {
              setNotice(message);
              setRefunding(null);
            }}
          />
          <Button variant="ghost" className="mt-2 min-h-10 text-sm" onClick={() => setRefunding(null)}>
            {t("cancel")}
          </Button>
        </div>
      ) : null}
      {orders.length === 0 ? (
        <EmptyState title={t("orders.empty")} body={t("orders.emptyBody")} />
      ) : (
        <div className="overflow-x-auto rounded-2xl border border-[var(--line)] bg-white">
          <table className="min-w-full text-start text-sm">
            <thead className="bg-[var(--paper)]">
              <tr>
                {[
                  t("orders.number"),
                  t("orders.items"),
                  t("orders.total"),
                  t("orders.payment"),
                  t("orders.cashier"),
                  t("orders.time"),
                  t("orders.status"),
                  "",
                ].map((h) => (
                  <th key={h || "actions"} className="px-3 py-3">
                    {h}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {orders.map((order) => (
                <tr key={order.id} className="border-t border-[var(--line)]">
                  <td className="px-3 py-3 font-bold">{order.order_number}</td>
                  <td className="px-3 py-3">
                    {order.lines.map((line) => `${line.name} x${line.quantity}`).join(", ")}
                  </td>
                  <td className="px-3 py-3">{formatSar(order.total_halalas)}</td>
                  <td className="px-3 py-3 uppercase">{t(order.payment_method)}</td>
                  <td className="px-3 py-3">{order.cashier_name}</td>
                  <td className="px-3 py-3">{formatDateTime(order.created_at)}</td>
                  <td className="px-3 py-3">{order.status}</td>
                  <td className="px-3 py-3">
                    <div className="flex flex-wrap gap-2">
                      <Button
                        variant="ghost"
                        className="min-h-10 text-sm"
                        disabled={busyId === order.id}
                        onClick={() => void reprint(order)}
                      >
                        {t("reprint")}
                      </Button>
                      <Button
                        variant="secondary"
                        className="min-h-10 text-sm"
                        disabled={busyId === order.id}
                        onClick={() => void saveReceipt(order)}
                      >
                        {t("saveReceipt")}
                      </Button>
                      {(order.status === "completed" || order.status === "paid" || order.status === "partially_refunded") &&
                      refundable(order) > 0 ? (
                        <Button
                          variant="secondary"
                          className="min-h-10 text-sm"
                          disabled={busyId === order.id}
                          onClick={() => {
                            setNotice("");
                            setRefunding(order);
                          }}
                        >
                          {t("refund")}
                        </Button>
                      ) : null}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <RefundList refunds={refunds} />
    </div>
  );
}
