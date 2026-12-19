"use client";

import { FormEvent, useCallback, useEffect, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Button, Card, PageHeader } from "@/components/ui";
import { FormError, FormNotice, StatusBadge, errorText } from "@/components/admin/StatusBadge";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  getGroupSettings,
  listLegalEntities,
  saveGroupSettings,
  saveLegalEntity,
  type GroupSettings,
  type LegalEntity,
} from "@/services/admin";

export default function GroupSettingsPage() {
  const { canGroup } = useAccess();
  return (
    <WorkspacePage workspace="admin" allowed={canGroup("group.businesses")}>
      <Settings />
    </WorkspacePage>
  );
}

const EMPTY_ENTITY = {
  name: "",
  legal_name_en: "",
  legal_name_ar: "",
  commercial_registration: "",
  vat_registered: false,
  vat_number: "",
  country: "SA",
  address: "",
  notes: "",
};

/** Group name and legal entities. Registration and VAT details are typed in by the owner, never assumed. */
function Settings() {
  const { t } = useI18n();
  const { canGroup } = useAccess();
  const [settings, setSettings] = useState<GroupSettings | null>(null);
  const [entities, setEntities] = useState<LegalEntity[]>([]);
  const [form, setForm] = useState(EMPTY_ENTITY);
  const [editing, setEditing] = useState<string | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const reload = useCallback(async () => {
    try {
      setSettings(await getGroupSettings());
      setEntities(await listLegalEntities());
    } catch (err) {
      setError(errorText(err));
    }
  }, []);
  useEffect(() => {
    void reload();
  }, [reload]);

  async function saveName(event: FormEvent) {
    event.preventDefault();
    if (!settings) return;
    try {
      await saveGroupSettings(settings.group_name, settings.require_admin_mfa);
      setNotice(t("grp.settings.saved"));
    } catch (err) {
      setError(errorText(err));
    }
  }

  async function saveEntity(event: FormEvent) {
    event.preventDefault();
    setError("");
    try {
      await saveLegalEntity({
        id: editing,
        ...form,
        legal_name_en: form.legal_name_en || null,
        legal_name_ar: form.legal_name_ar || null,
        commercial_registration: form.commercial_registration || null,
        vat_number: form.vat_number || null,
        address: form.address || null,
        notes: form.notes || null,
        active: true,
      });
      setForm(EMPTY_ENTITY);
      setEditing(null);
      setNotice(t("grp.settings.entitySaved"));
      await reload();
    } catch (err) {
      setError(errorText(err));
    }
  }

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.settings.title")} subtitle={t("grp.settings.subtitle")} />
      <FormError message={error} />
      <FormNotice message={notice} />
      {settings ? (
        <Card>
          <form onSubmit={saveName} className="flex flex-wrap items-end gap-3">
            <div className="min-w-64 flex-1">
              <label htmlFor="group-name">{t("grp.settings.groupName")}</label>
              <input
                id="group-name"
                value={settings.group_name}
                disabled={!canGroup("group.security")}
                onChange={(e) => setSettings({ ...settings, group_name: e.target.value })}
              />
            </div>
            {canGroup("group.security") ? <Button type="submit">{t("grp.common.save")}</Button> : null}
          </form>
        </Card>
      ) : null}
      <Card>
        <h3 className="font-display text-xl">{t("grp.settings.entities")}</h3>
        <p className="text-sm text-[var(--muted)]">{t("grp.settings.entitiesHint")}</p>
        <ul className="mt-3 divide-y divide-[var(--line)] text-sm">
          {entities.map((e) => (
            <li key={e.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
              <span>
                <span className="font-semibold">{e.name}</span>
                <span className="block text-xs text-[var(--muted)]">
                  {e.vat_registered ? `${t("grp.settings.vatNumber")}: ${e.vat_number}` : t("grp.settings.notVat")}
                  {e.commercial_registration ? ` · ${t("grp.settings.cr")}: ${e.commercial_registration}` : ""}
                </span>
              </span>
              <span className="flex items-center gap-2">
                <StatusBadge active={e.active} />
                <Button
                  variant="ghost"
                  className="min-h-9 px-3 text-xs"
                  onClick={() => {
                    setEditing(e.id);
                    setForm({
                      name: e.name,
                      legal_name_en: e.legal_name_en ?? "",
                      legal_name_ar: e.legal_name_ar ?? "",
                      commercial_registration: e.commercial_registration ?? "",
                      vat_registered: e.vat_registered,
                      vat_number: e.vat_number ?? "",
                      country: e.country,
                      address: e.address ?? "",
                      notes: e.notes ?? "",
                    });
                  }}
                >
                  {t("grp.common.edit")}
                </Button>
              </span>
            </li>
          ))}
          {entities.length === 0 ? <li className="py-2 text-[var(--muted)]">{t("grp.settings.noEntities")}</li> : null}
        </ul>
        <form onSubmit={saveEntity} className="mt-4 grid gap-3 md:grid-cols-2">
          <div>
            <label htmlFor="le-name">{t("grp.settings.entityName")}</label>
            <input id="le-name" required value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
          </div>
          <div>
            <label htmlFor="le-cr">{t("grp.settings.cr")}</label>
            <input id="le-cr" value={form.commercial_registration} onChange={(e) => setForm({ ...form, commercial_registration: e.target.value })} />
          </div>
          <div>
            <label htmlFor="le-en">{t("grp.settings.legalEn")}</label>
            <input id="le-en" value={form.legal_name_en} onChange={(e) => setForm({ ...form, legal_name_en: e.target.value })} />
          </div>
          <div>
            <label htmlFor="le-ar">{t("grp.settings.legalAr")}</label>
            <input id="le-ar" dir="rtl" value={form.legal_name_ar} onChange={(e) => setForm({ ...form, legal_name_ar: e.target.value })} />
          </div>
          <label className="m-0 flex items-center gap-3 font-semibold text-[var(--ink)]">
            <input type="checkbox" checked={form.vat_registered} onChange={(e) => setForm({ ...form, vat_registered: e.target.checked })} />
            {t("grp.settings.vatRegistered")}
          </label>
          <div>
            <label htmlFor="le-vat">{t("grp.settings.vatNumber")}</label>
            <input
              id="le-vat"
              inputMode="numeric"
              pattern="[0-9]{15}"
              disabled={!form.vat_registered}
              value={form.vat_number}
              onChange={(e) => setForm({ ...form, vat_number: e.target.value.replace(/\D/g, "") })}
            />
          </div>
          <div className="md:col-span-2">
            <label htmlFor="le-address">{t("grp.biz.address")}</label>
            <input id="le-address" value={form.address} onChange={(e) => setForm({ ...form, address: e.target.value })} />
          </div>
          <div className="flex gap-2 md:col-span-2">
            <Button type="submit">{editing ? t("grp.common.save") : t("grp.settings.addEntity")}</Button>
            {editing ? (
              <Button variant="ghost" onClick={() => { setEditing(null); setForm(EMPTY_ENTITY); }}>
                {t("grp.common.cancel")}
              </Button>
            ) : null}
          </div>
        </form>
      </Card>
    </div>
  );
}
