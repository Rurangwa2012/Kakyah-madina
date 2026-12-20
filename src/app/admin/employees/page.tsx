"use client";

import { businessName } from "@/utils/businessName";
import { FormEvent, useCallback, useEffect, useMemo, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Button, Card, PageHeader } from "@/components/ui";
import { FormError, FormNotice, StatusBadge, errorText } from "@/components/admin/StatusBadge";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import {
  assignMembership,
  createEmployee,
  listBusinesses,
  listEmployees,
  listRoles,
  revokeMembership,
  setEmployeeActive,
  type Business,
  type Employee,
  type Role,
} from "@/services/admin";

const GROUP = "group";

export default function EmployeesPage() {
  const { canGroup, access } = useAccess();
  const allowed = canGroup("group.users") || access.businesses.some((b) => b.permissions.includes("business.users"));
  return (
    <WorkspacePage workspace="admin" allowed={allowed}>
      <Employees />
    </WorkspacePage>
  );
}

/** Businesses (and the group level) where the caller may hand out roles. */
function useGrantTargets(businesses: Business[]) {
  const { canGroup, access } = useAccess();
  return useMemo(() => {
    const manageable = businesses.filter(
      (b) =>
        b.active &&
        (canGroup("group.users") ||
          access.businesses.find((x) => x.id === b.id)?.permissions.includes("business.users")),
    );
    return { manageable, group: canGroup("group.users") };
  }, [businesses, canGroup, access.businesses]);
}

function rolesFor(roles: Role[], businesses: Business[], target: string): Role[] {
  if (target === GROUP) return roles.filter((r) => r.scope === "group" && r.active);
  const type = businesses.find((b) => b.id === target)?.business_type;
  return roles.filter((r) => r.scope === "business" && r.business_type === type && r.active);
}

function Employees() {
  const { t } = useI18n();
  const { access } = useAccess();
  const [employees, setEmployees] = useState<Employee[]>([]);
  const [businesses, setBusinesses] = useState<Business[]>([]);
  const [roles, setRoles] = useState<Role[]>([]);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [query, setQuery] = useState("");
  const targets = useGrantTargets(businesses);

  const reload = useCallback(async () => {
    try {
      const [e, b, r] = await Promise.all([listEmployees(), listBusinesses(), listRoles()]);
      setEmployees(e);
      setBusinesses(b);
      setRoles(r);
    } catch (err) {
      setError(errorText(err));
    }
  }, []);

  useEffect(() => {
    void reload();
  }, [reload]);

  async function run(action: () => Promise<void>, done: string) {
    setError("");
    setNotice("");
    try {
      await action();
      setNotice(done);
      await reload();
    } catch (err) {
      setError(errorText(err));
    }
  }

  const visible = employees.filter(
    (e) => !query || `${e.name} ${e.email}`.toLowerCase().includes(query.trim().toLowerCase()),
  );

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.emp.title")} subtitle={t("grp.emp.subtitle")} />
      <FormError message={error} />
      <FormNotice message={notice} />
      {targets.manageable.length > 0 || targets.group ? (
        <CreateEmployee
          businesses={targets.manageable}
          allowGroup={targets.group}
          roles={roles}
          onCreated={(name) => run(async () => undefined, t("grp.emp.created", { name }))}
          onError={setError}
        />
      ) : null}
      <Card>
        <div className="mb-3 flex flex-wrap items-center justify-between gap-3">
          <h3 className="font-display text-xl">{t("grp.emp.list")}</h3>
          <input
            className="max-w-xs"
            type="search"
            aria-label={t("grp.emp.search")}
            placeholder={t("grp.emp.search")}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>
        <div className="overflow-x-auto">
          <table className="w-full min-w-[720px] text-sm" data-testid="employee-table">
            <thead>
              <tr className="border-b border-[var(--line)] text-xs uppercase tracking-wider text-[var(--muted)]">
                <th className="py-2 text-start">{t("grp.emp.name")}</th>
                <th className="py-2 text-start">{t("grp.emp.access")}</th>
                <th className="py-2 text-start">{t("grp.biz.status")}</th>
                <th className="py-2 text-end">{t("grp.common.actions")}</th>
              </tr>
            </thead>
            <tbody>
              {visible.map((employee) => (
                <EmployeeRow
                  key={employee.id}
                  employee={employee}
                  self={employee.id === access.userId}
                  businesses={businesses}
                  roles={roles}
                  targets={targets}
                  run={run}
                />
              ))}
            </tbody>
          </table>
        </div>
      </Card>
    </div>
  );
}

function CreateEmployee({
  businesses,
  allowGroup,
  roles,
  onCreated,
  onError,
}: {
  businesses: Business[];
  allowGroup: boolean;
  roles: Role[];
  onCreated: (name: string) => void;
  onError: (message: string) => void;
}) {
  const { t, locale } = useI18n();
  const [form, setForm] = useState({ name: "", email: "", password: "", target: "", role: "" });
  const [busy, setBusy] = useState(false);
  const target = form.target || businesses[0]?.id || (allowGroup ? GROUP : "");
  const options = rolesFor(roles, businesses, target);
  const role = options.some((r) => r.code === form.role) ? form.role : (options[0]?.code ?? "");

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    onError("");
    try {
      await createEmployee({
        name: form.name.trim(),
        email: form.email.trim(),
        password: form.password,
        businessId: target === GROUP ? null : target,
        roleCode: role,
      });
      onCreated(form.name.trim());
      setForm({ name: "", email: "", password: "", target, role });
    } catch (err) {
      onError(errorText(err));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card>
      <h3 className="font-display text-xl">{t("grp.emp.create")}</h3>
      <p className="mb-3 text-sm text-[var(--muted)]">{t("grp.emp.createHint")}</p>
      <form onSubmit={onSubmit} className="grid gap-3 md:grid-cols-2 xl:grid-cols-3" data-testid="create-employee">
        <div>
          <label htmlFor="emp-name">{t("grp.emp.name")}</label>
          <input id="emp-name" required maxLength={120} value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
        </div>
        <div>
          <label htmlFor="emp-email">{t("email")}</label>
          <input id="emp-email" required type="email" value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} />
        </div>
        <div>
          <label htmlFor="emp-password">{t("grp.emp.tempPassword")}</label>
          <input
            id="emp-password"
            required
            type="password"
            minLength={10}
            autoComplete="new-password"
            value={form.password}
            onChange={(e) => setForm({ ...form, password: e.target.value })}
          />
        </div>
        <div>
          <label htmlFor="emp-business">{t("grp.emp.business")}</label>
          <select id="emp-business" value={target} onChange={(e) => setForm({ ...form, target: e.target.value, role: "" })}>
            {businesses.map((b) => (
              <option key={b.id} value={b.id}>
                {businessName(b, locale)}
              </option>
            ))}
            {allowGroup ? <option value={GROUP}>{t("grp.emp.groupLevel")}</option> : null}
          </select>
        </div>
        <div>
          <label htmlFor="emp-role">{t("grp.emp.role")}</label>
          <select id="emp-role" value={role} onChange={(e) => setForm({ ...form, role: e.target.value })}>
            {options.map((r) => (
              <option key={r.code} value={r.code}>
                {r.name}
              </option>
            ))}
          </select>
        </div>
        <div className="flex items-end">
          <Button type="submit" disabled={busy || !role} className="w-full">
            {t("grp.emp.createButton")}
          </Button>
        </div>
      </form>
    </Card>
  );
}

function EmployeeRow({
  employee,
  self,
  businesses,
  roles,
  targets,
  run,
}: {
  employee: Employee;
  self: boolean;
  businesses: Business[];
  roles: Role[];
  targets: { manageable: Business[]; group: boolean };
  run: (action: () => Promise<void>, done: string) => Promise<void>;
}) {
  const { t } = useI18n();
  const [adding, setAdding] = useState(false);
  const [target, setTarget] = useState("");
  const [role, setRole] = useState("");
  const active = employee.memberships.filter((m) => m.active);
  const businessName = (id: string | null) =>
    id ? (businesses.find((b) => b.id === id)?.code ?? "—") : t("grp.emp.groupLevel");
  const roleName = (id: string) => roles.find((r) => r.id === id)?.name ?? "—";
  const chosenTarget = target || targets.manageable[0]?.id || (targets.group ? GROUP : "");
  const roleOptions = rolesFor(roles, businesses, chosenTarget);
  const chosenRole = roleOptions.some((r) => r.code === role) ? role : (roleOptions[0]?.code ?? "");

  return (
    <tr className="border-b border-[var(--line)] align-top" data-testid={`employee-${employee.email}`}>
      <td className="py-3 pe-3">
        <p className="font-semibold">{employee.name}</p>
        <p className="text-xs text-[var(--muted)]">{employee.email}</p>
      </td>
      <td className="py-3 pe-3">
        <div className="flex flex-wrap gap-1.5">
          {active.length === 0 ? <span className="text-xs text-[var(--muted)]">{t("grp.emp.noAccess")}</span> : null}
          {active.map((m) => (
            <span key={m.id} className="inline-flex items-center gap-1 rounded-full bg-[var(--paper)] py-1 pe-1 ps-3 text-xs ring-1 ring-[var(--line)]">
              <span className="font-mono">{businessName(m.business_id)}</span>
              <span>· {roleName(m.role_id)}</span>
              {!self ? (
                <button
                  type="button"
                  aria-label={t("grp.emp.revoke")}
                  title={t("grp.emp.revoke")}
                  onClick={() => void run(() => revokeMembership(m.id, "admin screen"), t("grp.emp.revoked"))}
                  className="ms-1 flex h-6 w-6 items-center justify-center rounded-full text-[var(--muted)] hover:bg-red-100 hover:text-red-800"
                >
                  ×
                </button>
              ) : null}
            </span>
          ))}
        </div>
        {adding ? (
          <div className="mt-2 flex flex-wrap items-center gap-2">
            <select className="w-auto" aria-label={t("grp.emp.business")} value={chosenTarget} onChange={(e) => { setTarget(e.target.value); setRole(""); }}>
              {targets.manageable.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.code}
                </option>
              ))}
              {targets.group ? <option value={GROUP}>{t("grp.emp.groupLevel")}</option> : null}
            </select>
            <select className="w-auto" aria-label={t("grp.emp.role")} value={chosenRole} onChange={(e) => setRole(e.target.value)}>
              {roleOptions.map((r) => (
                <option key={r.code} value={r.code}>
                  {r.name}
                </option>
              ))}
            </select>
            <Button
              className="min-h-10 px-4 text-sm"
              disabled={!chosenRole}
              onClick={() =>
                void run(
                  () => assignMembership(employee.id, chosenTarget === GROUP ? null : chosenTarget, chosenRole),
                  t("grp.emp.granted"),
                ).then(() => setAdding(false))
              }
            >
              {t("grp.emp.grant")}
            </Button>
          </div>
        ) : null}
      </td>
      <td className="py-3 pe-3">
        <StatusBadge active={employee.active} />
      </td>
      <td className="py-3 text-end">
        {self ? (
          <span className="text-xs text-[var(--muted)]">{t("grp.emp.you")}</span>
        ) : (
          <div className="flex flex-wrap justify-end gap-2">
            {targets.manageable.length > 0 || targets.group ? (
              <Button variant="ghost" className="min-h-10 px-3 text-sm" onClick={() => setAdding((v) => !v)}>
                {t("grp.emp.addAccess")}
              </Button>
            ) : null}
            <Button
              variant={employee.active ? "danger" : "secondary"}
              className="min-h-10 px-3 text-sm"
              onClick={() =>
                void run(
                  () => setEmployeeActive(employee.id, !employee.active),
                  employee.active ? t("grp.emp.deactivated") : t("grp.emp.activated"),
                )
              }
            >
              {employee.active ? t("grp.emp.deactivate") : t("grp.emp.activate")}
            </Button>
          </div>
        )}
      </td>
    </tr>
  );
}
