"use client";

import { useEffect, useState } from "react";
import { Card, PageHeader } from "@/components/ui";
import { PendingModule } from "@/components/PendingModule";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { listBranches, type Branch } from "@/services/admin";
import type { BusinessType } from "@/services/access";

/**
 * Foundation screen of a business workspace that has no operations yet (Catering, Laundry):
 * the business profile, branches and the person's role, plus what is planned. No figures are shown.
 */
export function BusinessWorkspace({
  type,
  phase,
  planned,
}: {
  type: BusinessType;
  phase: number;
  planned: string[];
}) {
  const { t } = useI18n();
  const { business } = useAccess();
  const current = business(type);
  const [branches, setBranches] = useState<Branch[]>([]);
  const [error, setError] = useState("");

  useEffect(() => {
    if (!current) return;
    listBranches(current.id)
      .then(setBranches)
      .catch((err: unknown) => setError(err instanceof Error ? err.message : "error"));
  }, [current]);

  if (!current) return null;
  return (
    <div className="space-y-4" data-testid={`workspace-${type}`}>
      <PageHeader title={current.name} subtitle={t(`grp.ws.${type}.subtitle`)} />
      <div className="grid gap-4 lg:grid-cols-3">
        <Card>
          <h3 className="mb-2 text-xs font-bold uppercase tracking-wider text-[var(--muted)]">{t("grp.ws.profile")}</h3>
          <dl className="space-y-2 text-sm">
            <div className="flex justify-between gap-3">
              <dt className="text-[var(--muted)]">{t("grp.biz.code")}</dt>
              <dd className="font-mono">{current.code}</dd>
            </div>
            <div className="flex justify-between gap-3">
              <dt className="text-[var(--muted)]">{t("grp.biz.status")}</dt>
              <dd>{current.active ? t("grp.common.active") : t("grp.common.inactive")}</dd>
            </div>
            <div className="flex justify-between gap-3">
              <dt className="text-[var(--muted)]">{t("grp.ws.myRoles")}</dt>
              <dd className="text-end">{current.roles.join(", ") || t("grp.ws.groupAccess")}</dd>
            </div>
          </dl>
        </Card>
        <Card className="lg:col-span-2">
          <h3 className="mb-2 text-xs font-bold uppercase tracking-wider text-[var(--muted)]">{t("grp.biz.branches")}</h3>
          {error ? <p className="text-sm text-red-700">{error}</p> : null}
          {branches.length === 0 ? (
            <p className="text-sm text-[var(--muted)]">{t("grp.ws.noBranches")}</p>
          ) : (
            <ul className="divide-y divide-[var(--line)] text-sm">
              {branches.map((b) => (
                <li key={b.id} className="flex justify-between py-2">
                  <span>{b.name}</span>
                  <span className="font-mono text-[var(--muted)]">{b.code}</span>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
      <PendingModule phase={phase} items={planned} />
    </div>
  );
}
