"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Card, PageHeader } from "@/components/ui";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { listBusinesses, listEmployees, listRoles } from "@/services/admin";

export default function AdminHomePage() {
  return (
    <WorkspacePage workspace="admin">
      <AdminHome />
    </WorkspacePage>
  );
}

function AdminHome() {
  const { t } = useI18n();
  const { canGroup, access } = useAccess();
  const [counts, setCounts] = useState<{ businesses: number; employees: number; active: number; roles: number } | null>(null);

  useEffect(() => {
    Promise.all([listBusinesses(), listEmployees(), listRoles()])
      .then(([b, e, r]) =>
        setCounts({ businesses: b.length, employees: e.length, active: e.filter((x) => x.active).length, roles: r.length }),
      )
      .catch(() => setCounts(null));
  }, []);

  const anyBusiness = (p: string) => access.businesses.some((b) => b.permissions.includes(p));
  const sections = [
    { href: "/admin/businesses", key: "businesses", show: canGroup("group.businesses") || anyBusiness("business.settings") },
    { href: "/admin/employees", key: "employees", show: canGroup("group.users") || anyBusiness("business.users") },
    { href: "/admin/roles", key: "roles", show: canGroup("group.roles") || canGroup("group.users") },
    { href: "/admin/activity", key: "activity", show: canGroup("group.audit") || anyBusiness("business.audit") },
    { href: "/admin/settings", key: "groupSettings", show: canGroup("group.businesses") },
    { href: "/admin/security", key: "security", show: true },
  ].filter((s) => s.show);

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.admin.title")} subtitle={t("grp.admin.subtitle")} />
      {counts ? (
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          {(
            [
              ["grp.admin.countBusinesses", counts.businesses],
              ["grp.admin.countEmployees", counts.employees],
              ["grp.admin.countActive", counts.active],
              ["grp.admin.countRoles", counts.roles],
            ] as const
          ).map(([label, value]) => (
            <Card key={label}>
              <p className="text-xs font-semibold uppercase tracking-wider text-[var(--muted)]">{t(label)}</p>
              <p className="font-display mt-1 text-3xl tabular-nums">{value}</p>
            </Card>
          ))}
        </div>
      ) : null}
      <div className="grid gap-3 md:grid-cols-2 lg:grid-cols-3">
        {sections.map((s) => (
          <Link key={s.href} href={s.href} className="block rounded-2xl focus:outline-none focus-visible:ring-4 focus-visible:ring-[var(--gold)]">
            <Card className="h-full hover:shadow-md">
              <p className="font-display text-xl">{t(`grp.nav.${s.key}`)}</p>
              <p className="mt-1 text-sm text-[var(--muted)]">{t(`grp.admin.hint.${s.key}`)}</p>
            </Card>
          </Link>
        ))}
      </div>
    </div>
  );
}
