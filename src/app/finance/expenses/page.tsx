"use client";

import { useCallback, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { Amount, ErrorText, FinanceSection, errorMessage } from "@/components/finance/ledgerUi";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { decideExpense, evidenceUrl, listExpensesToReview, uploadExpenseEvidence, type ReviewExpense } from "@/services/ledger";
import { businessName } from "@/utils/businessName";

export default function FinanceExpensesPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.expense.approve"]} title={t("led.exp.title")} subtitle={t("led.exp.subtitle")}>
      <ExpenseReview />
    </FinanceSection>
  );
}

function ExpenseReview() {
  const { t } = useI18n();
  const [rows, setRows] = useState<ReviewExpense[] | null>(null);
  const [error, setError] = useState("");
  const load = useCallback(() => {
    listExpensesToReview()
      .then((r) => {
        setRows(r);
        setError("");
      })
      .catch((err) => setError(errorMessage(err)));
  }, []);
  useEffect(load, [load]);
  return (
    <div className="space-y-3" data-testid="expense-review">
      <ErrorText error={error} />
      {rows && rows.length === 0 ? (
        <Card>
          <p className="text-sm text-[var(--muted)]">{t("led.exp.none")}</p>
        </Card>
      ) : null}
      {rows?.map((e) => <ExpenseCard key={e.id} expense={e} onDone={load} />)}
    </div>
  );
}

function ExpenseCard({ expense, onDone }: { expense: ReviewExpense; onDone: () => void }) {
  const { t, locale } = useI18n();
  const { access } = useAccess();
  const [note, setNote] = useState("");
  const [error, setError] = useState("");
  const mine = expense.created_by === access.userId;
  const business = access.businesses.find((b) => b.id === expense.business_id);
  const canDecide = Boolean(business?.permissions.includes("finance.expense.approve") || access.groupPermissions.includes("finance.expense.approve"));
  const run = async (fn: () => Promise<void>) => {
    try {
      await fn();
      setError("");
      onDone();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const open = async () => {
    try {
      const url = await evidenceUrl(expense.evidence_path as string);
      window.open(url, "_blank", "noopener,noreferrer");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="expense-card">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="font-semibold">
            {t(`expenseCats.${expense.category}`)} · {expense.description}
          </p>
          <p className="text-sm text-[var(--muted)]">
            {expense.date_key} · {businessName(business, locale)} · {t(expense.payment_method)} · {expense.created_by_name}
          </p>
          <p className="mt-1 text-xs">
            {expense.shift_id ? <span className="me-2 rounded bg-amber-50 px-1.5 text-amber-900">{t("led.exp.drawer")}</span> : null}
            {expense.supplier_name ? <span className="me-2">{t("led.exp.supplier")}: {expense.supplier_name}</span> : null}
            {expense.tax_invoice_ref ? (
              <span>
                {t("led.exp.invoice")}: {expense.tax_invoice_ref} · {t("led.exp.vat")} <Amount value={expense.vat_halalas} />
              </span>
            ) : (
              <span className="text-[var(--muted)]">{t("led.exp.noInvoice")}</span>
            )}
          </p>
        </div>
        <p className="font-display text-2xl">
          <Amount value={expense.amount_halalas} />
        </p>
      </div>
      <div className="no-print mt-3 flex flex-wrap items-center gap-2">
        {expense.evidence_path ? (
          <button type="button" className="rounded-xl px-3 py-2 text-sm font-semibold ring-1 ring-[var(--line)]" onClick={open}>
            {t("led.exp.viewEvidence")}
          </button>
        ) : mine || business?.permissions.includes("finance.expense.record") ? (
          <label className="cursor-pointer rounded-xl px-3 py-2 text-sm font-semibold ring-1 ring-[var(--line)]">
            {t("led.exp.attach")}
            <input
              type="file"
              accept="image/*,application/pdf"
              className="sr-only"
              onChange={(e) => {
                const file = e.target.files?.[0];
                if (file) void run(() => uploadExpenseEvidence(expense, file));
              }}
            />
          </label>
        ) : (
          <span className="text-sm text-amber-900">{t("led.exp.noEvidence")}</span>
        )}
      </div>
      {canDecide ? (
        mine ? (
          <p className="mt-2 text-xs font-semibold text-amber-900">{t("led.exp.own")}</p>
        ) : (
          <div className="no-print mt-3 flex flex-wrap items-end gap-2">
            <div className="min-w-56 flex-1">
              <label htmlFor={`exp-note-${expense.id}`}>{t("led.journals.note")}</label>
              <input id={`exp-note-${expense.id}`} value={note} onChange={(e) => setNote(e.target.value)} />
            </div>
            <Button variant="secondary" onClick={() => run(() => decideExpense(expense.id, true, note))}>
              {t("led.approve")}
            </Button>
            <Button variant="danger" disabled={note.trim().length < 3} onClick={() => run(() => decideExpense(expense.id, false, note))}>
              {t("led.reject")}
            </Button>
          </div>
        )
      ) : null}
      <ErrorText error={error} />
    </Card>
  );
}
