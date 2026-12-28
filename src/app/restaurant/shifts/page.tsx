"use client";

import { FormEvent, useEffect, useState } from "react";
import { ProtectedPage } from "@/components/ProtectedPage";
import { Button, Card, PageHeader } from "@/components/ui";
import { useAccess } from "@/hooks/useAccess";
import { useAuth } from "@/hooks/useAuth";
import {
  closeShift,
  getOpenShift,
  listCashMovements,
  listShifts,
  openShift,
  recordCashMovement,
  type TransferAccount,
  reviewShift,
  type CashMovement,
  type Shift,
} from "@/services/shifts";
import { formatSar, sarToHalalas } from "@/utils/money";
import { formatDateTime } from "@/utils/date";
import { useI18n } from "@/i18n/I18nProvider";

export default function ShiftsPage() {
  return (
    <ProtectedPage allow={["owner", "cashier"]}>
      <ShiftsView />
    </ProtectedPage>
  );
}

function ShiftsView() {
  const { profile } = useAuth();
  const { can } = useAccess();
  const { t } = useI18n();
  const [open, setOpen] = useState<Shift | null>(null);
  const [history, setHistory] = useState<Shift[]>([]);
  const [moves, setMoves] = useState<CashMovement[]>([]);
  const [openingSar, setOpeningSar] = useState("0");
  const [actualSar, setActualSar] = useState("0");
  const [note, setNote] = useState("");
  const [moveType, setMoveType] = useState<"cash_in" | "cash_out">("cash_in");
  const [moveSar, setMoveSar] = useState("0");
  const [reason, setReason] = useState("");
  const [moveAccount, setMoveAccount] = useState<TransferAccount>("safe");
  const [message, setMessage] = useState("");
  const [reviewNotes, setReviewNotes] = useState<Record<string, string>>({});

  async function refresh() {
    if (!profile) return;
    const current = await getOpenShift(profile.id);
    setOpen(current);
    setHistory(await listShifts());
    if (current) setMoves(await listCashMovements(current.id));
  }

  useEffect(() => {
    void refresh();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [profile?.id]);

  async function onOpen(event: FormEvent) {
    event.preventDefault();
    setMessage("");
    try {
      await openShift(sarToHalalas(Number(openingSar)), "POS-01");
      await refresh();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    }
  }

  async function onClose(event: FormEvent) {
    event.preventDefault();
    setMessage("");
    try {
      await closeShift(sarToHalalas(Number(actualSar)), note);
      await refresh();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    }
  }

  async function onMove(event: FormEvent) {
    event.preventDefault();
    try {
      await recordCashMovement(moveType, sarToHalalas(Number(moveSar)), reason, moveAccount);
      setReason("");
      await refresh();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    }
  }

  async function onReview(shift: Shift) {
    setMessage("");
    try {
      await reviewShift(shift.id, reviewNotes[shift.id] ?? "");
      await refresh();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    }
  }

  return (
    <div>
      <PageHeader title={t("shifts.title")} subtitle={t("shifts.subtitle")} />
      {message ? <p className="mb-3 text-sm text-[var(--spice)]">{message}</p> : null}
      {!open ? (
        <Card>
          <h3 className="font-display text-2xl">{t("shifts.openTitle")}</h3>
          <p className="text-sm text-[var(--muted)]">
            {profile?.name} · POS-01
          </p>
          <form onSubmit={onOpen} className="mt-3 grid gap-3 md:grid-cols-2">
            <div>
              <label>{t("shifts.openingCash")}</label>
              <input value={openingSar} onChange={(e) => setOpeningSar(e.target.value)} type="number" min={0} step="0.01" />
            </div>
            <div className="flex items-end">
              <Button type="submit">{t("shifts.open")}</Button>
            </div>
          </form>
        </Card>
      ) : (
        <div className="grid gap-4 md:grid-cols-2">
          <Card>
            <h3 className="font-display text-2xl">{t("shifts.openTitle")}</h3>
            <p>
              {t("shifts.opened")}: {formatDateTime(open.opened_at)}
            </p>
            <p>
              {t("shifts.openingCash")}: {formatSar(open.opening_cash_halalas)}
            </p>
            <p className="mt-2 text-xs text-[var(--muted)]">{t("fin.shift.noDoubleCount")}</p>
            <form onSubmit={onMove} className="mt-3 space-y-2">
              <select value={moveType} onChange={(e) => setMoveType(e.target.value as "cash_in" | "cash_out")}>
                <option value="cash_in">{t("shifts.cashIn")}</option>
                <option value="cash_out">{t("shifts.cashOut")}</option>
              </select>
              <input type="number" min={0} step="0.01" value={moveSar} onChange={(e) => setMoveSar(e.target.value)} />
              <select aria-label={t("led.transfer.label")} value={moveAccount} onChange={(e) => setMoveAccount(e.target.value as TransferAccount)}>
                {(["safe", "bank", "owner_capital", "owner_drawings"] as TransferAccount[]).map((a) => (
                  <option key={a} value={a}>
                    {t(`led.transfer.${a}`)}
                  </option>
                ))}
              </select>
              <input value={reason} onChange={(e) => setReason(e.target.value)} placeholder={t("shifts.reason")} />
              <Button type="submit">{t("save")}</Button>
            </form>
            <div className="mt-3 text-sm">
              {moves.map((row) => (
                <p key={row.id}>
                  {row.type} {formatSar(row.amount_halalas)} · {row.reason}
                </p>
              ))}
            </div>
          </Card>
          <Card>
            <h3 className="font-display text-2xl">{t("shifts.closeTitle")}</h3>
            <form onSubmit={onClose} className="space-y-3">
              <div>
                <label>{t("shifts.actualCash")}</label>
                <input type="number" min={0} step="0.01" value={actualSar} onChange={(e) => setActualSar(e.target.value)} />
              </div>
              <div>
                <label>{t("shifts.note")}</label>
                <input value={note} onChange={(e) => setNote(e.target.value)} />
              </div>
              <Button type="submit">{t("shifts.close")}</Button>
            </form>
          </Card>
        </div>
      )}
      <Card className="mt-4">
        <h3 className="font-display text-2xl">{t("shifts.history")}</h3>
        <div className="overflow-x-auto">
          <table className="min-w-full text-start text-sm" data-testid="shift-history">
            <thead>
              <tr>
                {[t("orders.cashier"), t("shifts.opened"), t("fin.shift.opening"), t("fin.shift.cashSales"), t("fin.shift.groupCash"),
                  t("fin.shift.cashIn"), t("fin.shift.cashRefunds"), t("fin.shift.cashExpenses"), t("fin.shift.cashOut"),
                  t("fin.shift.expected"), t("fin.shift.actual"), t("fin.shift.difference"), t("fin.shift.electronic"), t("orders.status"), ""].map(
                  (h, i) => (
                    <th key={i} className="px-2 py-2">{h}</th>
                  ),
                )}
              </tr>
            </thead>
            <tbody>
              {history.map((row) => {
                const money = (value: number | null) => (value == null ? "—" : formatSar(value));
                return (
                  <tr key={row.id} className="border-t border-[var(--line)] align-top">
                    <td className="px-2 py-2">{row.cashier_name}</td>
                    <td className="px-2 py-2">{formatDateTime(row.opened_at)}</td>
                    <td className="px-2 py-2">{formatSar(row.opening_cash_halalas)}</td>
                    <td className="px-2 py-2">{money(row.cash_sales_halalas)}</td>
                    <td className="px-2 py-2">{money(row.cash_group_payments_halalas)}</td>
                    <td className="px-2 py-2">{money(row.cash_in_halalas)}</td>
                    <td className="px-2 py-2">{money(row.cash_refunds_halalas)}</td>
                    <td className="px-2 py-2">{money(row.cash_expenses_halalas)}</td>
                    <td className="px-2 py-2">{money(row.cash_out_halalas)}</td>
                    <td className="px-2 py-2">{money(row.expected_cash_halalas)}</td>
                    <td className="px-2 py-2">{money(row.actual_cash_halalas)}</td>
                    <td className={`px-2 py-2 ${row.cash_difference_halalas ? "font-bold text-[var(--spice)]" : ""}`}>
                      {money(row.cash_difference_halalas)}
                    </td>
                    <td className="px-2 py-2">{money(row.electronic_halalas)}</td>
                    <td className="px-2 py-2">
                      {t(`fin.shift.${row.status}`)}
                      {row.closing_note ? <span className="block text-xs">{row.closing_note}</span> : null}
                      {row.review_note ? <span className="block text-xs">{row.review_note}</span> : null}
                    </td>
                    <td className="px-2 py-2">
                      {can("restaurant", "restaurant.shift.review") && row.status === "closed" ? (
                        <div className="flex gap-2">
                          <input
                            className="max-w-40"
                            placeholder={t("fin.shift.reviewNote")}
                            value={reviewNotes[row.id] ?? ""}
                            onChange={(e) => setReviewNotes({ ...reviewNotes, [row.id]: e.target.value })}
                          />
                          <Button className="min-h-10 text-sm" onClick={() => void onReview(row)}>
                            {t("fin.shift.review")}
                          </Button>
                        </div>
                      ) : null}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </Card>
    </div>
  );
}
