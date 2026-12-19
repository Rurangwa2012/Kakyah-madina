"use client";

import { FormEvent, useCallback, useEffect, useMemo, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Button, Card, PageHeader } from "@/components/ui";
import { FormError, FormNotice, errorText } from "@/components/admin/StatusBadge";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  createRole,
  listPermissions,
  listRolePermissions,
  listRoles,
  setRolePermissions,
  type Permission,
  type Role,
} from "@/services/admin";
import type { BusinessType } from "@/services/access";
import { cn } from "@/utils/format";

const LOCKED = new Set(["super_admin", "group_owner"]);
type Filter = "group" | BusinessType;
const FILTERS: Filter[] = ["group", "restaurant", "catering", "laundry", "other"];

export default function RolesPage() {
  const { canGroup } = useAccess();
  return (
    <WorkspacePage workspace="admin" allowed={canGroup("group.roles") || canGroup("group.users")}>
      <Roles />
    </WorkspacePage>
  );
}

function Roles() {
  const { t } = useI18n();
  const { canGroup } = useAccess();
  const editable = canGroup("group.roles");
  const [roles, setRoles] = useState<Role[]>([]);
  const [permissions, setPermissions] = useState<Permission[]>([]);
  const [grants, setGrants] = useState<Array<{ role_id: string; permission_code: string }>>([]);
  const [filter, setFilter] = useState<Filter>("restaurant");
  const [selected, setSelected] = useState<string>("");
  const [draft, setDraft] = useState<string[]>([]);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const reload = useCallback(async () => {
    try {
      const [r, p, g] = await Promise.all([listRoles(), listPermissions(), listRolePermissions()]);
      setRoles(r);
      setPermissions(p);
      setGrants(g);
    } catch (err) {
      setError(errorText(err));
    }
  }, []);
  useEffect(() => {
    void reload();
  }, [reload]);

  const shown = roles.filter((r) => (filter === "group" ? r.scope === "group" : r.business_type === filter));
  const role = roles.find((r) => r.id === selected) ?? shown[0];
  const held = useMemo(
    () => new Set(grants.filter((g) => g.role_id === role?.id).map((g) => g.permission_code)),
    [grants, role?.id],
  );
  useEffect(() => setDraft([...held]), [held]);

  const relevant = permissions.filter((p) =>
    role?.scope === "business"
      ? p.scope === "business" && (p.workspace === "any" || p.workspace === "admin" || p.workspace === "finance" || p.workspace === role.business_type)
      : true,
  );

  async function save() {
    if (!role) return;
    setError("");
    setNotice("");
    try {
      await setRolePermissions(role.code, draft);
      setNotice(t("grp.roles.saved", { role: role.name }));
      await reload();
    } catch (err) {
      setError(errorText(err));
    }
  }

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.roles.title")} subtitle={t("grp.roles.subtitle")} />
      <FormError message={error} />
      <FormNotice message={notice} />
      <div role="tablist" aria-label={t("grp.roles.filter")} className="inline-flex flex-wrap rounded-2xl bg-white p-1 ring-1 ring-[var(--line)]">
        {FILTERS.map((f) => (
          <button
            key={f}
            type="button"
            role="tab"
            aria-selected={filter === f}
            onClick={() => {
              setFilter(f);
              setSelected("");
            }}
            className={cn(
              "min-h-10 rounded-xl px-4 text-sm font-semibold",
              filter === f ? "bg-[var(--spice)] text-white" : "hover:bg-[var(--paper)]",
            )}
          >
            {t(`grp.roles.scope.${f}`)}
          </button>
        ))}
      </div>
      <div className="grid gap-4 lg:grid-cols-[280px_1fr]">
        <Card className="p-2">
          <ul>
            {shown.map((r) => (
              <li key={r.id}>
                <button
                  type="button"
                  onClick={() => setSelected(r.id)}
                  className={cn(
                    "w-full rounded-xl px-3 py-2.5 text-start text-sm",
                    role?.id === r.id ? "bg-[var(--paper)] font-bold" : "hover:bg-[var(--paper)]",
                  )}
                >
                  {r.name}
                  {LOCKED.has(r.code) ? <span className="ms-2 text-xs text-[var(--muted)]">{t("grp.roles.locked")}</span> : null}
                </button>
              </li>
            ))}
            {shown.length === 0 ? <li className="p-3 text-sm text-[var(--muted)]">{t("grp.roles.none")}</li> : null}
          </ul>
        </Card>
        {role ? (
          <Card data-testid="role-editor">
            <h3 className="font-display text-2xl">{role.name}</h3>
            <p className="text-sm text-[var(--muted)]">{role.description}</p>
            <fieldset className="mt-4 grid gap-2 md:grid-cols-2" disabled={!editable || LOCKED.has(role.code)}>
              <legend className="sr-only">{t("grp.roles.permissions")}</legend>
              {relevant.map((p) => (
                <label key={p.code} className="m-0 flex items-start gap-3 rounded-xl p-2 font-normal text-[var(--ink)] hover:bg-[var(--paper)]">
                  <input
                    type="checkbox"
                    checked={draft.includes(p.code)}
                    onChange={(e) =>
                      setDraft((d) => (e.target.checked ? [...d, p.code] : d.filter((c) => c !== p.code)))
                    }
                  />
                  <span>
                    <span className="block text-sm font-semibold">{t(`grp.perm.${p.code.replace(/\./g, "_")}`)}</span>
                    <span className="block font-mono text-xs text-[var(--muted)]">{p.code}</span>
                  </span>
                </label>
              ))}
            </fieldset>
            {editable && !LOCKED.has(role.code) ? (
              <Button className="mt-4" onClick={() => void save()}>
                {t("grp.roles.save")}
              </Button>
            ) : (
              <p className="mt-4 text-xs text-[var(--muted)]">{t("grp.roles.readOnly")}</p>
            )}
          </Card>
        ) : null}
      </div>
      {editable ? <CreateRole onCreated={reload} onError={setError} /> : null}
    </div>
  );
}

function CreateRole({ onCreated, onError }: { onCreated: () => Promise<void>; onError: (m: string) => void }) {
  const { t } = useI18n();
  const [form, setForm] = useState({ code: "", name: "", scope: "business" as "group" | "business", type: "restaurant" as BusinessType, description: "" });
  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    try {
      await createRole({
        code: form.code.trim().toLowerCase(),
        name: form.name.trim(),
        scope: form.scope,
        business_type: form.scope === "group" ? null : form.type,
        description: form.description,
      });
      setForm({ ...form, code: "", name: "", description: "" });
      await onCreated();
    } catch (err) {
      onError(errorText(err));
    }
  }
  return (
    <Card>
      <h3 className="font-display text-xl">{t("grp.roles.create")}</h3>
      <form onSubmit={onSubmit} className="mt-3 grid gap-3 md:grid-cols-2 xl:grid-cols-5">
        <div>
          <label htmlFor="role-code">{t("grp.roles.code")}</label>
          <input id="role-code" required pattern="[a-z][a-z0-9_]{1,40}" value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value })} />
        </div>
        <div>
          <label htmlFor="role-name">{t("grp.roles.name")}</label>
          <input id="role-name" required value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        </div>
        <div>
          <label htmlFor="role-scope">{t("grp.roles.scopeLabel")}</label>
          <select id="role-scope" value={form.scope} onChange={(e) => setForm({ ...form, scope: e.target.value as "group" | "business" })}>
            <option value="business">{t("grp.roles.scopeBusiness")}</option>
            <option value="group">{t("grp.roles.scope.group")}</option>
          </select>
        </div>
        <div>
          <label htmlFor="role-type">{t("grp.biz.type")}</label>
          <select id="role-type" disabled={form.scope === "group"} value={form.type} onChange={(e) => setForm({ ...form, type: e.target.value as BusinessType })}>
            {(["restaurant", "catering", "laundry", "other"] as const).map((type) => (
              <option key={type} value={type}>
                {t(`grp.roles.scope.${type}`)}
              </option>
            ))}
          </select>
        </div>
        <div className="flex items-end">
          <Button type="submit" className="w-full">
            {t("grp.roles.createButton")}
          </Button>
        </div>
      </form>
    </Card>
  );
}
