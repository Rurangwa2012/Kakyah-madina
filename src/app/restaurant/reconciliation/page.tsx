"use client";

import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { ProtectedPage } from "@/components/ProtectedPage";
import { Button, Card, PageHeader } from "@/components/ui";
import { getReconciliation, recordSettlementReport, type ReconciliationRow } from "@/services/finance";
import { addDays, toDateKey } from "@/utils/date";
import { formatSar, sarToHalalas } from "@/utils/money";
import { useI18n } from "@/i18n/I18nProvider";
import { PAYMENT_METHODS } from "@/types";

export default function ReconciliationPage() {
  return (
    <ProtectedPage allow={["owner"]} need="finance.payment.reconcile">
      <Reconciliation />
    </ProtectedPage>
  );
}

const ELECTRONIC = PAYMENT_METHODS.filter((method) => method !== "cash");

function Reconciliation() {
  const { t } = useI18n();
  const [from, setFrom] = useState(addDays(toDateKey(), -6));
  const [to, setTo] = useState(toDateKey());
  const [rows, setRows] = useState<ReconciliationRow[]>([]);
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const key = useRef(crypto.randomUUID());
  const [form, setForm] = useState({
    source: "terminal" as "terminal" | "bank",
    business_date: toDateKey(),
    payment_method: "mada",
    terminal_id: "POS-01",
    gross: "0",
    refunds: "0",
    fees: "0",
    net: "0",
    reference: "",
    settlement_date: "",
    notes: "",
  });

  const load = useCallback(async () => {
    try {
      setRows(await getReconciliation(from, to));
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    }
  }, [from, to, t]);

  useEffect(() => {
    void load();
  }, [load]);

  async function save(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setMessage("");
    try {
      await recordSettlementReport({
        source: form.source,
        business_date: form.business_date,
        payment_method: form.payment_method,
        terminal_id: form.terminal_id,
        reported_gross_halalas: sarToHalalas(Number(form.gross) || 0),
        reported_refunds_halalas: sarToHalalas(Number(form.refunds) || 0),
        fees_halalas: sarToHalalas(Number(form.fees) || 0),
        reported_net_halalas: sarToHalalas(Number(form.net) || 0),
        reference: form.reference,
        settlement_date: form.settlement_date,
        notes: form.notes,
        idempotency_key: key.current,
      });
      key.current = crypto.randomUUID();
      setMessage(t("fin.recon.saved"));
      setForm({ ...form, gross: "0", refunds: "0", fees: "0", net: "0", reference: "", notes: "" });
      await load();
    } catch (err) {
      setMessage(err instanceof Error ? err.message : t("somethingWrong"));
    } finally {
      setBusy(false);
    }
  }

  const field = (name: keyof typeof form, label: string, type = "text") => (
    <div>
      <label>{label}</label>
      <input
        name={`recon-${name}`}
        type={type}
        step={type === "number" ? "0.01" : undefined}
        min={type === "number" ? 0 : undefined}
        value={form[name]}
        onChange={(e) => setForm({ ...form, [name]: e.target.value })}
      />
    </div>
  );

  return (
    <div className="space-y-4">
      <PageHeader title={t("fin.recon.title")} subtitle={t("fin.recon.subtitle")} />
      {message ? <p className="text-sm text-[var(--spice)]">{message}</p> : null}
      <Card>
        <form onSubmit={save} className="grid gap-3 md:grid-cols-4">
          <div>
            <label>{t("fin.recon.source")}</label>
            <select value={form.source} onChange={(e) => setForm({ ...form, source: e.target.value as "terminal" | "bank" })}>
              <option value="terminal">{t("fin.recon.terminal")}</option>
              <option value="bank">{t("fin.recon.bank")}</option>
            </select>
          </div>
          {field("business_date", t("fin.recon.date"), "date")}
          <div>
            <label>{t("fin.recon.method")}</label>
            <select value={form.payment_method} onChange={(e) => setForm({ ...form, payment_method: e.target.value })}>
              <option value="all">{t("fin.recon.all")}</option>
              {ELECTRONIC.map((method) => (
                <option key={method} value={method}>
                  {t(method)}
                </option>
              ))}
            </select>
          </div>
          {field("terminal_id", t("fin.recon.terminalId"))}
          {field("gross", t("fin.recon.gross"), "number")}
          {field("refunds", t("fin.recon.refunds"), "number")}
          {field("fees", t("fin.recon.fees"), "number")}
          {field("net", t("fin.recon.net"), "number")}
          {field("reference", t("fin.recon.reference"))}
          {field("settlement_date", t("fin.recon.settlementDate"), "date")}
          <div className="md:col-span-2">{field("notes", t("fin.recon.notes"))}</div>
          <div className="md:col-span-4">
            <Button type="submit" disabled={busy}>
              {t("fin.recon.save")}
            </Button>
          </div>
        </form>
      </Card>
      <Card>
        <div className="mb-3 flex flex-wrap items-end gap-2">
          <div>
            <label>{t("fin.recon.from")}</label>
            <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} />
          </div>
          <div>
            <label>{t("fin.recon.to")}</label>
            <input type="date" value={to} onChange={(e) => setTo(e.target.value)} />
          </div>
        </div>
        <div className="overflow-x-auto">
          <table className="min-w-full text-start text-sm" data-testid="reconciliation">
            <thead>
              <tr>
                {[t("fin.recon.date"), t("fin.recon.method"), `${t("fin.recon.system")} +`, `${t("fin.recon.system")} −`,
                  t("fin.recon.system"), t("fin.recon.reported"), t("fin.recon.fees"), t("fin.recon.net"), t("fin.recon.difference")].map((h, i) => (
                  <th key={i} className="px-2 py-2">{h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => (
                <tr key={`${row.business_date}-${row.payment_method}`} className="border-t border-[var(--line)]">
                  <td className="px-2 py-2">{row.business_date}</td>
                  <td className="px-2 py-2">{row.payment_method === "all" ? t("fin.recon.all") : t(row.payment_method)}</td>
                  <td className="px-2 py-2">{formatSar(row.system_received)}</td>
                  <td className="px-2 py-2">{formatSar(row.system_refunded)}</td>
                  <td className="px-2 py-2">{formatSar(row.system_net)}</td>
                  <td className="px-2 py-2">{row.reports ? formatSar(row.reported_gross - row.reported_refunds) : t("fin.recon.noReport")}</td>
                  <td className="px-2 py-2">{row.reports ? formatSar(row.fees) : "—"}</td>
                  <td className="px-2 py-2">{row.reports ? formatSar(row.reported_net) : "—"}</td>
                  <td className={`px-2 py-2 ${row.difference ? "font-bold text-[var(--spice)]" : ""}`}>
                    {row.difference == null ? "—" : formatSar(row.difference)}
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
