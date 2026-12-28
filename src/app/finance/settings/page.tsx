"use client";

import { useCallback, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import {
  DataTable,
  DateField,
  ErrorText,
  FinanceSection,
  ScopeFilters,
  accountName,
  errorMessage,
  useLedgerScope,
} from "@/components/finance/ledgerUi";
import { useI18n } from "@/i18n/I18nProvider";
import {
  getFinanceSettings,
  listAccounts,
  listMappings,
  queueHistory,
  saveAccount,
  saveEntitySettings,
  saveFinanceSettings,
  setMapping,
  type LedgerAccount,
  type LedgerBusiness,
  type LedgerEntity,
} from "@/services/ledger";
import { businessName } from "@/utils/businessName";
import { halalasToSar, sarToHalalas } from "@/utils/money";

export default function FinanceSettingsPage() {
  const { t } = useI18n();
  return (
    <FinanceSection need={["finance.period.close", "finance.adjustment.approve", "business.settings"]} title={t("led.set.title")} subtitle={t("led.set.subtitle")}>
      <Settings />
    </FinanceSection>
  );
}

function Settings() {
  const scope = useLedgerScope();
  const entity = scope.entity;
  const [accounts, setAccounts] = useState<LedgerAccount[]>([]);
  const loadAccounts = useCallback(() => {
    if (entity) listAccounts(entity.id).then(setAccounts).catch(() => setAccounts([]));
  }, [entity]);
  useEffect(loadAccounts, [loadAccounts]);
  return (
    <div className="space-y-4">
      <ScopeFilters scope={scope} withBranch={false} />
      {entity ? (
        <>
          <EntitySettings entity={entity} onSaved={scope.reload} />
          {entity.businesses.filter((b) => b.can.includes("business.settings")).map((b) => (
            <ExpenseLimits key={b.id} business={b} />
          ))}
          {entity.can.includes("finance.adjustment.approve") ? (
            <>
              <Mappings entity={entity} accounts={accounts} />
              <ChartOfAccounts entity={entity} accounts={accounts} onSaved={loadAccounts} />
            </>
          ) : null}
          {entity.businesses
            .filter((b) => b.can.includes("finance.journal.post") && b.can.includes("finance.period.close"))
            .map((b) => (
              <HistoryQueue key={b.id} business={b} startDate={entity.ledger_start_date} />
            ))}
        </>
      ) : null}
    </div>
  );
}

function EntitySettings({ entity, onSaved }: { entity: LedgerEntity; onSaved: () => void }) {
  const { t } = useI18n();
  const [vat, setVat] = useState(entity.vat_status);
  const [period, setPeriod] = useState(entity.vat_return_period);
  const [start, setStart] = useState(entity.ledger_start_date ?? "");
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const can = entity.can.includes("finance.period.close");
  const save = async () => {
    try {
      await saveEntitySettings(entity.id, vat, period, start || null);
      setError("");
      setSaved(true);
      onSaved();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="entity-settings">
      <h3 className="font-display text-lg">{t("led.set.entity")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.set.entityHint")}</p>
      <dl className="mt-2 grid gap-2 text-sm sm:grid-cols-2">
        <div>
          <dt className="text-[var(--muted)]">{t("led.set.legalName")}</dt>
          <dd>{entity.legal_name_en || entity.name}</dd>
        </div>
        <div>
          <dt className="text-[var(--muted)]">{t("led.set.vatNumber")}</dt>
          <dd dir="ltr">{entity.vat_number ?? t("led.vat.noNumber")}</dd>
        </div>
      </dl>
      <div className="mt-3 grid gap-3 sm:grid-cols-3">
        <div>
          <label htmlFor="set-vat">{t("led.set.vatStatus")}</label>
          <select id="set-vat" value={vat} disabled={!can} onChange={(e) => setVat(e.target.value)}>
            {["unknown", "not_registered", "registered", "group_registered"].map((v) => (
              <option key={v} value={v}>
                {t(`led.vatStatus.${v}`)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="set-period">{t("led.set.returnPeriod")}</label>
          <select id="set-period" value={period} disabled={!can} onChange={(e) => setPeriod(e.target.value)}>
            <option value="monthly">{t("led.set.monthly")}</option>
            <option value="quarterly">{t("led.set.quarterly")}</option>
          </select>
        </div>
        <DateField id="set-start" label={t("led.set.cutoff")} value={start} onChange={setStart} />
      </div>
      <p className="mt-2 rounded-xl bg-amber-50 px-3 py-2 text-sm text-amber-900">{t("led.set.cutoffWarning")}</p>
      {can ? (
        <Button className="mt-3" onClick={save}>
          {t("led.set.save")}
        </Button>
      ) : null}
      {saved ? <span className="ms-3 text-sm text-emerald-800">{t("led.set.saved")}</span> : null}
      <ErrorText error={error} />
    </Card>
  );
}

function ExpenseLimits({ business }: { business: LedgerBusiness }) {
  const { t, locale } = useI18n();
  const [limit, setLimit] = useState("");
  const [evidence, setEvidence] = useState("");
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  useEffect(() => {
    getFinanceSettings(business.id)
      .then((s) => {
        setLimit(s?.drawer_expense_limit_halalas == null ? "" : String(halalasToSar(s.drawer_expense_limit_halalas)));
        setEvidence(s?.evidence_required_above_halalas == null ? "" : String(halalasToSar(s.evidence_required_above_halalas)));
      })
      .catch((err) => setError(errorMessage(err)));
  }, [business.id]);
  const save = async () => {
    try {
      await saveFinanceSettings(
        business.id,
        limit.trim() === "" ? null : sarToHalalas(Number(limit)),
        evidence.trim() === "" ? null : sarToHalalas(Number(evidence)),
      );
      setSaved(true);
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="expense-limits">
      <h3 className="font-display text-lg">
        {t("led.set.limits")} · {businessName(business, locale)}
      </h3>
      <div className="mt-3 grid gap-3 sm:grid-cols-2">
        <div>
          <label htmlFor={`lim-${business.id}`}>{t("led.set.drawerLimit")}</label>
          <input id={`lim-${business.id}`} inputMode="decimal" value={limit} onChange={(e) => setLimit(e.target.value)} />
          <p className="mt-1 text-xs text-[var(--muted)]">{t("led.set.drawerLimitHint")}</p>
        </div>
        <div>
          <label htmlFor={`ev-${business.id}`}>{t("led.set.evidenceAbove")}</label>
          <input id={`ev-${business.id}`} inputMode="decimal" value={evidence} onChange={(e) => setEvidence(e.target.value)} />
          <p className="mt-1 text-xs text-[var(--muted)]">{t("led.set.evidenceHint")}</p>
        </div>
      </div>
      <Button className="mt-3" variant="ghost" onClick={save}>
        {t("led.set.save")}
      </Button>
      {saved ? <span className="ms-3 text-sm text-emerald-800">{t("led.set.saved")}</span> : null}
      <ErrorText error={error} />
    </Card>
  );
}

function Mappings({ entity, accounts }: { entity: LedgerEntity; accounts: LedgerAccount[] }) {
  const { t, locale } = useI18n();
  const [rows, setRows] = useState<Array<{ id: string; business_id: string | null; mapping_key: string; account_id: string }>>([]);
  const [newKey, setNewKey] = useState("");
  const [newAccount, setNewAccount] = useState("");
  const [error, setError] = useState("");
  const load = useCallback(() => {
    listMappings(entity.id).then(setRows).catch((err) => setError(errorMessage(err)));
  }, [entity.id]);
  useEffect(load, [load]);
  const change = async (key: string, business: string | null, account: string) => {
    try {
      await setMapping(entity.id, business, key, account);
      setError("");
      load();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  const options = accounts.filter((a) => a.active);
  return (
    <Card data-testid="account-mappings">
      <h3 className="font-display text-lg">{t("led.set.mappings")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.set.mappingsHint")}</p>
      <ErrorText error={error} />
      <DataTable head={[{ label: t("led.set.key") }, { label: t("led.scope.business") }, { label: t("led.col.account") }]}>
        {rows.map((r) => (
          <tr key={r.id} className="border-b border-[var(--line)]">
            <td className="py-2 pe-3 font-mono text-xs" dir="ltr">
              {r.mapping_key}
            </td>
            <td className="py-2 pe-3">{r.business_id ? businessName(entity.businesses.find((b) => b.id === r.business_id), locale) : t("led.set.allBusinesses")}</td>
            <td className="py-2 pe-3">
              <select aria-label={r.mapping_key} value={r.account_id} onChange={(e) => change(r.mapping_key, r.business_id, e.target.value)}>
                {options.map((a) => (
                  <option key={a.id} value={a.id}>
                    {a.code} {accountName(a, locale)}
                  </option>
                ))}
              </select>
            </td>
          </tr>
        ))}
      </DataTable>
      <div className="mt-3 flex flex-wrap items-end gap-2">
        <div>
          <label htmlFor="map-key">{t("led.set.newKey")}</label>
          <input id="map-key" dir="ltr" placeholder="expense.fuel" value={newKey} onChange={(e) => setNewKey(e.target.value.toLowerCase())} />
        </div>
        <div className="min-w-56">
          <label htmlFor="map-account">{t("led.col.account")}</label>
          <select id="map-account" value={newAccount} onChange={(e) => setNewAccount(e.target.value)}>
            <option value="">{t("led.journals.chooseAccount")}</option>
            {options.map((a) => (
              <option key={a.id} value={a.id}>
                {a.code} {accountName(a, locale)}
              </option>
            ))}
          </select>
        </div>
        <Button variant="ghost" disabled={!newAccount || !/^[a-z_]+(\.[a-z_]+)+$/.test(newKey)} onClick={() => change(newKey, null, newAccount).then(() => setNewKey(""))}>
          {t("led.set.addMapping")}
        </Button>
      </div>
    </Card>
  );
}

const CLASSES: Record<string, string[]> = {
  asset: ["cash", "current_asset", "noncurrent_asset"],
  liability: ["current_liability", "noncurrent_liability"],
  equity: ["equity"],
  revenue: ["revenue", "contra_revenue", "other_income"],
  expense: ["cost_of_sales", "operating_expense"],
};

function ChartOfAccounts({ entity, accounts, onSaved }: { entity: LedgerEntity; accounts: LedgerAccount[]; onSaved: () => void }) {
  const { t, locale } = useI18n();
  const blank = { code: "", name: "", name_ar: "", name_ms: "", class: "expense", subclass: "operating_expense", cash_flow_section: "operating", reconcile: false, active: true };
  const [form, setForm] = useState(blank);
  const [error, setError] = useState("");
  const edit = (a: LedgerAccount) =>
    setForm({
      code: a.code,
      name: a.name,
      name_ar: a.name_ar ?? "",
      name_ms: a.name_ms ?? "",
      class: a.class,
      subclass: a.subclass,
      cash_flow_section: a.cash_flow_section ?? "operating",
      reconcile: a.reconcile,
      active: a.active,
    });
  const save = async () => {
    try {
      await saveAccount(entity.id, form);
      setForm(blank);
      setError("");
      onSaved();
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card data-testid="chart-of-accounts">
      <h3 className="font-display text-lg">{t("led.set.chart")}</h3>
      <p className="text-sm text-[var(--muted)]">{t("led.set.chartHint")}</p>
      <div className="mt-3 max-h-96 overflow-y-auto">
        <DataTable head={[{ label: t("led.col.account") }, { label: t("led.set.class") }, { label: t("led.col.status") }, { label: "" }]}>
          {accounts.map((a) => (
            <tr key={a.id} className="border-b border-[var(--line)]">
              <td className="py-1.5 pe-3">
                <span dir="ltr">{a.code}</span> {accountName(a, locale)}
              </td>
              <td className="py-1.5 pe-3">{t(`led.subclass.${a.subclass}`)}</td>
              <td className="py-1.5 pe-3">{a.active ? t("led.set.active") : t("led.set.inactive")}</td>
              <td className="py-1.5 pe-3">
                <button type="button" className="text-sm underline" onClick={() => edit(a)}>
                  {t("led.set.edit")}
                </button>
              </td>
            </tr>
          ))}
        </DataTable>
      </div>
      <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <div>
          <label htmlFor="acc-code">{t("led.set.code")}</label>
          <input id="acc-code" dir="ltr" value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value })} />
        </div>
        <div>
          <label htmlFor="acc-name">{t("led.set.nameEn")}</label>
          <input id="acc-name" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        </div>
        <div>
          <label htmlFor="acc-name-ar">{t("led.set.nameAr")}</label>
          <input id="acc-name-ar" dir="rtl" value={form.name_ar} onChange={(e) => setForm({ ...form, name_ar: e.target.value })} />
        </div>
        <div>
          <label htmlFor="acc-name-ms">{t("led.set.nameMs")}</label>
          <input id="acc-name-ms" value={form.name_ms} onChange={(e) => setForm({ ...form, name_ms: e.target.value })} />
        </div>
        <div>
          <label htmlFor="acc-class">{t("led.set.class")}</label>
          <select id="acc-class" value={form.class} onChange={(e) => setForm({ ...form, class: e.target.value, subclass: CLASSES[e.target.value][0] })}>
            {Object.keys(CLASSES).map((c) => (
              <option key={c} value={c}>
                {t(`led.class.${c}`)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="acc-subclass">{t("led.set.subclass")}</label>
          <select id="acc-subclass" value={form.subclass} onChange={(e) => setForm({ ...form, subclass: e.target.value })}>
            {CLASSES[form.class].map((c) => (
              <option key={c} value={c}>
                {t(`led.subclass.${c}`)}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="acc-cf">{t("led.set.cashFlow")}</label>
          <select id="acc-cf" value={form.cash_flow_section} onChange={(e) => setForm({ ...form, cash_flow_section: e.target.value })}>
            {["operating", "investing", "financing"].map((c) => (
              <option key={c} value={c}>
                {t(`led.cf.${c}`)}
              </option>
            ))}
          </select>
        </div>
        <div className="flex items-end gap-4 text-sm">
          <label className="flex items-center gap-2">
            <input type="checkbox" checked={form.reconcile} onChange={(e) => setForm({ ...form, reconcile: e.target.checked })} />
            {t("led.set.reconcile")}
          </label>
          <label className="flex items-center gap-2">
            <input type="checkbox" checked={form.active} onChange={(e) => setForm({ ...form, active: e.target.checked })} />
            {t("led.set.active")}
          </label>
        </div>
      </div>
      <Button className="mt-3" variant="ghost" disabled={!/^\d{4,6}$/.test(form.code) || form.name.trim().length < 2} onClick={save}>
        {t("led.set.saveAccount")}
      </Button>
      <ErrorText error={error} />
    </Card>
  );
}

function HistoryQueue({ business, startDate }: { business: LedgerBusiness; startDate: string | null }) {
  const { t, locale } = useI18n();
  const [result, setResult] = useState("");
  const [error, setError] = useState("");
  const run = async () => {
    try {
      const n = await queueHistory(business.id, startDate as string);
      setResult(t("led.set.historyQueued", { count: n }));
      setError("");
    } catch (err) {
      setError(errorMessage(err));
    }
  };
  return (
    <Card>
      <h3 className="font-display text-lg">
        {t("led.set.history")} · {businessName(business, locale)}
      </h3>
      <p className="text-sm text-[var(--muted)]">{t("led.set.historyHint")}</p>
      <Button className="mt-3" variant="ghost" disabled={!startDate} onClick={run}>
        {t("led.set.historyRun")}
      </Button>
      {result ? <span className="ms-3 text-sm text-emerald-800">{result}</span> : null}
      <ErrorText error={error} />
    </Card>
  );
}
