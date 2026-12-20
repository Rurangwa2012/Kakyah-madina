"use client";

import { businessName } from "@/utils/businessName";
import { useEffect, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { Card, PageHeader } from "@/components/ui";
import { FormError, errorText } from "@/components/admin/StatusBadge";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { listActivity, listBusinesses, type ActivityEntry, type Business } from "@/services/admin";
import { formatDateTime } from "@/utils/date";

export default function ActivityPage() {
  const { canGroup, access } = useAccess();
  const allowed = canGroup("group.audit") || access.businesses.some((b) => b.permissions.includes("business.audit"));
  return (
    <WorkspacePage workspace="admin" allowed={allowed}>
      <Activity />
    </WorkspacePage>
  );
}

/** Activity logs; the database returns only entries of businesses the person may audit. */
function Activity() {
  const { t, locale } = useI18n();
  const { canGroup } = useAccess();
  const [scope, setScope] = useState<string>("all");
  const [logs, setLogs] = useState<ActivityEntry[]>([]);
  const [businesses, setBusinesses] = useState<Business[]>([]);
  const [error, setError] = useState("");

  useEffect(() => {
    listBusinesses().then(setBusinesses).catch(() => setBusinesses([]));
  }, []);
  useEffect(() => {
    listActivity(scope)
      .then((rows) => {
        setLogs(rows);
        setError("");
      })
      .catch((err: unknown) => setError(errorText(err)));
  }, [scope]);

  const code = (id: string | null) => (id ? (businesses.find((b) => b.id === id)?.code ?? "—") : t("grp.activity.group"));

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.activity.title")} subtitle={t("grp.activity.subtitle")} />
      <div className="max-w-xs">
        <label htmlFor="activity-scope">{t("grp.activity.scope")}</label>
        <select id="activity-scope" value={scope} onChange={(e) => setScope(e.target.value)}>
          <option value="all">{t("grp.activity.all")}</option>
          {canGroup("group.audit") ? <option value="group">{t("grp.activity.group")}</option> : null}
          {businesses.map((b) => (
            <option key={b.id} value={b.id}>
              {businessName(b, locale)}
            </option>
          ))}
        </select>
      </div>
      <FormError message={error} />
      <Card>
        <div className="overflow-x-auto">
          <table className="w-full min-w-[640px] text-sm" data-testid="activity-table">
            <thead>
              <tr className="border-b border-[var(--line)] text-xs uppercase tracking-wider text-[var(--muted)]">
                <th className="py-2 text-start">{t("grp.activity.time")}</th>
                <th className="py-2 text-start">{t("grp.activity.business")}</th>
                <th className="py-2 text-start">{t("grp.activity.who")}</th>
                <th className="py-2 text-start">{t("grp.activity.what")}</th>
              </tr>
            </thead>
            <tbody>
              {logs.map((log) => (
                <tr key={log.id} className="border-b border-[var(--line)] align-top">
                  <td className="whitespace-nowrap py-2 pe-3 tabular-nums">{formatDateTime(log.created_at)}</td>
                  <td className="py-2 pe-3 font-mono text-xs">{code(log.business_id)}</td>
                  <td className="py-2 pe-3">{log.actor_name}</td>
                  <td className="py-2">{log.message}</td>
                </tr>
              ))}
              {logs.length === 0 ? (
                <tr>
                  <td colSpan={4} className="py-6 text-center text-[var(--muted)]">
                    {t("grp.activity.empty")}
                  </td>
                </tr>
              ) : null}
            </tbody>
          </table>
        </div>
      </Card>
    </div>
  );
}
