"use client";

import { businessName } from "@/utils/businessName";
import { FormEvent, useCallback, useEffect, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Button, Card, PageHeader } from "@/components/ui";
import { FormError, FormNotice, StatusBadge, errorText } from "@/components/admin/StatusBadge";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  listBranches,
  listBusinesses,
  listLegalEntities,
  saveBranch,
  saveBusiness,
  saveBusinessNames,
  type Branch,
  type Business,
  type LegalEntity,
} from "@/services/admin";
import type { BusinessType } from "@/services/access";
import { cn } from "@/utils/format";

export default function BusinessesPage() {
  const { canGroup, access } = useAccess();
  const allowed = canGroup("group.businesses") || access.businesses.some((b) => b.permissions.includes("business.settings"));
  return (
    <WorkspacePage workspace="admin" allowed={allowed}>
      <Businesses />
    </WorkspacePage>
  );
}

function Businesses() {
  const { t, locale } = useI18n();
  const { canGroup, refresh } = useAccess();
  const group = canGroup("group.businesses");
  const [businesses, setBusinesses] = useState<Business[]>([]);
  const [entities, setEntities] = useState<LegalEntity[]>([]);
  const [selected, setSelected] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const reload = useCallback(async () => {
    try {
      setBusinesses(await listBusinesses());
      if (group) setEntities(await listLegalEntities());
    } catch (err) {
      setError(errorText(err));
    }
  }, [group]);
  useEffect(() => {
    void reload();
  }, [reload]);

  const current = businesses.find((b) => b.id === selected) ?? businesses[0];
  const done = async (message: string) => {
    setNotice(message);
    setError("");
    await reload();
    await refresh();
  };

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.biz.title")} subtitle={t("grp.biz.subtitle")} />
      <FormError message={error} />
      <FormNotice message={notice} />
      <div className="grid gap-4 lg:grid-cols-[300px_1fr]">
        <div className="space-y-3">
          <Card className="p-2">
            <ul>
              {businesses.map((b) => (
                <li key={b.id}>
                  <button
                    type="button"
                    onClick={() => setSelected(b.id)}
                    className={cn(
                      "flex w-full items-center justify-between gap-2 rounded-xl px-3 py-2.5 text-start",
                      current?.id === b.id ? "bg-[var(--paper)]" : "hover:bg-[var(--paper)]",
                    )}
                  >
                    <span className="min-w-0">
                      <span className="block truncate text-sm font-semibold">{businessName(b, locale)}</span>
                      <span className="block font-mono text-xs text-[var(--muted)]">{b.code}</span>
                    </span>
                    <StatusBadge active={b.active} />
                  </button>
                </li>
              ))}
            </ul>
          </Card>
          {group ? <NewBusiness onSaved={(id) => { setSelected(id); void done(t("grp.biz.saved")); }} onError={setError} /> : null}
        </div>
        {current ? (
          <div className="space-y-4">
            <BusinessForm
              key={current.id}
              business={current}
              entities={entities}
              group={group}
              onSaved={() => void done(t("grp.biz.saved"))}
              onError={setError}
            />
            <Branches business={current} onError={setError} onSaved={() => setNotice(t("grp.biz.branchSaved"))} />
          </div>
        ) : null}
      </div>
    </div>
  );
}

function BusinessForm({
  business,
  entities,
  group,
  onSaved,
  onError,
}: {
  business: Business;
  entities: LegalEntity[];
  group: boolean;
  onSaved: () => void;
  onError: (m: string) => void;
}) {
  const { t } = useI18n();
  const [form, setForm] = useState({
    name: business.name,
    name_ar: business.name_ar ?? "",
    name_ms: business.name_ms ?? "",
    description: business.description,
    contact_phone: business.contact_phone ?? "",
    contact_email: business.contact_email ?? "",
    address: business.address ?? "",
    hours: business.operating_hours?.summary ?? "",
    legal_entity_id: business.legal_entity_id ?? "",
    active: business.active,
  });

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    try {
      await saveBusiness({
        id: business.id,
        code: business.code,
        name: form.name,
        description: form.description,
        business_type: business.business_type,
        legal_entity_id: form.legal_entity_id || null,
        contact_phone: form.contact_phone,
        contact_email: form.contact_email,
        address: form.address,
        operating_hours: form.hours ? { summary: form.hours } : {},
        active: form.active,
      });
      await saveBusinessNames(business.id, form.name_ar, form.name_ms);
      onSaved();
    } catch (err) {
      onError(errorText(err));
    }
  }

  return (
    <Card data-testid="business-form">
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <h3 className="font-display text-2xl">{business.name}</h3>
        <span className="rounded-full bg-[var(--paper)] px-2.5 py-0.5 font-mono text-xs">{business.code}</span>
        <span className="rounded-full bg-[var(--paper)] px-2.5 py-0.5 text-xs">{t(`grp.roles.scope.${business.business_type}`)}</span>
      </div>
      <form onSubmit={onSubmit} className="grid gap-3 md:grid-cols-2">
        <div>
          <label htmlFor="biz-name">{t("grp.biz.name")}</label>
          <input id="biz-name" required value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        </div>
        <div>
          <label htmlFor="biz-name-ar">{t("grp.biz.nameAr")}</label>
          <input id="biz-name-ar" dir="rtl" lang="ar" maxLength={160} value={form.name_ar} onChange={(e) => setForm({ ...form, name_ar: e.target.value })} />
        </div>
        <div>
          <label htmlFor="biz-name-ms">{t("grp.biz.nameMs")}</label>
          <input id="biz-name-ms" lang="ms" maxLength={160} value={form.name_ms} onChange={(e) => setForm({ ...form, name_ms: e.target.value })} />
        </div>
        <div className="md:col-span-2">
          <label htmlFor="biz-entity">{t("grp.biz.legalEntity")}</label>
          <select
            id="biz-entity"
            disabled={!group}
            value={form.legal_entity_id}
            onChange={(e) => setForm({ ...form, legal_entity_id: e.target.value })}
          >
            <option value="">{t("grp.biz.noEntity")}</option>
            {entities.map((le) => (
              <option key={le.id} value={le.id}>
                {le.name}
              </option>
            ))}
          </select>
        </div>
        <div className="md:col-span-2">
          <label htmlFor="biz-description">{t("grp.biz.description")}</label>
          <textarea id="biz-description" rows={2} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} />
        </div>
        <div>
          <label htmlFor="biz-phone">{t("grp.biz.phone")}</label>
          <input id="biz-phone" value={form.contact_phone} onChange={(e) => setForm({ ...form, contact_phone: e.target.value })} />
        </div>
        <div>
          <label htmlFor="biz-email">{t("email")}</label>
          <input id="biz-email" type="email" value={form.contact_email} onChange={(e) => setForm({ ...form, contact_email: e.target.value })} />
        </div>
        <div>
          <label htmlFor="biz-address">{t("grp.biz.address")}</label>
          <input id="biz-address" value={form.address} onChange={(e) => setForm({ ...form, address: e.target.value })} />
        </div>
        <div>
          <label htmlFor="biz-hours">{t("grp.biz.hours")}</label>
          <input id="biz-hours" placeholder={t("grp.biz.hoursHint")} value={form.hours} onChange={(e) => setForm({ ...form, hours: e.target.value })} />
        </div>
        <label className="m-0 flex items-center gap-3 font-semibold text-[var(--ink)] md:col-span-2">
          <input type="checkbox" disabled={!group} checked={form.active} onChange={(e) => setForm({ ...form, active: e.target.checked })} />
          {t("grp.biz.activeLabel")}
        </label>
        <div className="md:col-span-2">
          <Button type="submit">{t("grp.common.save")}</Button>
        </div>
      </form>
    </Card>
  );
}

function NewBusiness({ onSaved, onError }: { onSaved: (id: string) => void; onError: (m: string) => void }) {
  const { t } = useI18n();
  const [form, setForm] = useState({ code: "", name: "", type: "other" as BusinessType });
  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    try {
      const id = await saveBusiness({
        id: null,
        code: form.code.trim().toUpperCase(),
        name: form.name.trim(),
        description: "",
        business_type: form.type,
        legal_entity_id: null,
        contact_phone: "",
        contact_email: "",
        address: "",
        operating_hours: {},
        active: true,
      });
      setForm({ code: "", name: "", type: "other" });
      onSaved(id);
    } catch (err) {
      onError(errorText(err));
    }
  }
  return (
    <Card>
      <h3 className="font-display text-lg">{t("grp.biz.add")}</h3>
      <form onSubmit={onSubmit} className="mt-2 space-y-3">
        <div>
          <label htmlFor="new-biz-code">{t("grp.biz.code")}</label>
          <input id="new-biz-code" required pattern="[A-Za-z0-9][A-Za-z0-9-]{1,31}" placeholder="KY-…" value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value })} />
        </div>
        <div>
          <label htmlFor="new-biz-name">{t("grp.biz.name")}</label>
          <input id="new-biz-name" required value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        </div>
        <div>
          <label htmlFor="new-biz-type">{t("grp.biz.type")}</label>
          <select id="new-biz-type" value={form.type} onChange={(e) => setForm({ ...form, type: e.target.value as BusinessType })}>
            {(["restaurant", "catering", "laundry", "other"] as const).map((type) => (
              <option key={type} value={type}>
                {t(`grp.roles.scope.${type}`)}
              </option>
            ))}
          </select>
        </div>
        <Button type="submit" className="w-full">
          {t("grp.biz.addButton")}
        </Button>
      </form>
    </Card>
  );
}

function Branches({ business, onError, onSaved }: { business: Business; onError: (m: string) => void; onSaved: () => void }) {
  const { t } = useI18n();
  const [branches, setBranches] = useState<Branch[]>([]);
  const [form, setForm] = useState({ code: "", name: "", address: "", phone: "" });
  const reload = useCallback(() => {
    listBranches(business.id).then(setBranches).catch((err: unknown) => onError(errorText(err)));
  }, [business.id, onError]);
  useEffect(() => reload(), [reload]);

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    try {
      await saveBranch({ id: null, business_id: business.id, ...form, active: true });
      setForm({ code: "", name: "", address: "", phone: "" });
      onSaved();
      reload();
    } catch (err) {
      onError(errorText(err));
    }
  }

  async function toggle(branch: Branch) {
    try {
      await saveBranch({
        id: branch.id,
        business_id: business.id,
        code: branch.code,
        name: branch.name,
        address: branch.address ?? "",
        phone: branch.phone ?? "",
        active: !branch.active,
      });
      reload();
    } catch (err) {
      onError(errorText(err));
    }
  }

  return (
    <Card>
      <h3 className="font-display text-xl">{t("grp.biz.branches")}</h3>
      <ul className="mt-2 divide-y divide-[var(--line)] text-sm">
        {branches.map((b) => (
          <li key={b.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
            <span>
              <span className="font-semibold">{b.name}</span> <span className="font-mono text-xs text-[var(--muted)]">{b.code}</span>
              {b.address ? <span className="block text-xs text-[var(--muted)]">{b.address}</span> : null}
            </span>
            <span className="flex items-center gap-2">
              <StatusBadge active={b.active} />
              <Button variant="ghost" className="min-h-9 px-3 text-xs" onClick={() => void toggle(b)}>
                {b.active ? t("grp.emp.deactivate") : t("grp.emp.activate")}
              </Button>
            </span>
          </li>
        ))}
        {branches.length === 0 ? <li className="py-2 text-[var(--muted)]">{t("grp.ws.noBranches")}</li> : null}
      </ul>
      <form onSubmit={onSubmit} className="mt-3 grid gap-3 md:grid-cols-5">
        <input aria-label={t("grp.biz.code")} placeholder={t("grp.biz.code")} required pattern="[A-Za-z0-9][A-Za-z0-9-]{0,31}" value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value })} />
        <input aria-label={t("grp.biz.branchName")} placeholder={t("grp.biz.branchName")} required value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        <input aria-label={t("grp.biz.address")} placeholder={t("grp.biz.address")} value={form.address} onChange={(e) => setForm({ ...form, address: e.target.value })} />
        <input aria-label={t("grp.biz.phone")} placeholder={t("grp.biz.phone")} value={form.phone} onChange={(e) => setForm({ ...form, phone: e.target.value })} />
        <Button type="submit">{t("grp.biz.addBranch")}</Button>
      </form>
    </Card>
  );
}
