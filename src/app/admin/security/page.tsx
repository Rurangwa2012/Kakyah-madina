"use client";

import { useEffect, useState } from "react";
import { WorkspacePage } from "@/components/WorkspaceGate";
import { OwnerMfaCard } from "@/components/OwnerMfaCard";
import { AuditIntegrityCard, MfaReadinessCard } from "@/components/admin/SecurityReadiness";
import { Button, Card, PageHeader } from "@/components/ui";
import { FormError, FormNotice, errorText } from "@/components/admin/StatusBadge";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { getSupabase } from "@/lib/supabase";
import { getGroupSettings, saveGroupSettings, type GroupSettings } from "@/services/admin";

export default function SecurityPage() {
  return (
    <WorkspacePage workspace="admin">
      <Security />
    </WorkspacePage>
  );
}

function Security() {
  const { t } = useI18n();
  const { canGroup } = useAccess();
  const [settings, setSettings] = useState<GroupSettings | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  useEffect(() => {
    getGroupSettings().then(setSettings).catch((err: unknown) => setError(errorText(err)));
  }, []);

  async function toggleMfa(value: boolean) {
    if (!settings) return;
    setError("");
    setNotice("");
    try {
      await saveGroupSettings(settings.group_name, value);
      setSettings({ ...settings, require_admin_mfa: value });
      setNotice(t("grp.security.saved"));
    } catch (err) {
      setError(errorText(err));
    }
  }

  return (
    <div className="space-y-5">
      <PageHeader title={t("grp.security.title")} subtitle={t("grp.security.subtitle")} />
      <FormError message={error} />
      <FormNotice message={notice} />
      <div className="grid gap-4 lg:grid-cols-2">
        <Card>
          <h3 className="font-display text-xl">{t("grp.security.policy")}</h3>
          <ul className="mt-2 space-y-2 text-sm">
            <li>• {t("grp.security.p1")}</li>
            <li>• {t("grp.security.p2")}</li>
            <li>• {t("grp.security.p3")}</li>
            <li>• {t("grp.security.p4")}</li>
            <li>• {t("grp.security.p5")}</li>
          </ul>
        </Card>
        <Card>
          <h3 className="font-display text-xl">{t("grp.security.sessions")}</h3>
          <p className="mt-1 text-sm text-[var(--muted)]">{t("grp.security.sessionsHint")}</p>
          <Button
            variant="ghost"
            className="mt-3"
            onClick={() => void getSupabase().auth.signOut({ scope: "global" })}
          >
            {t("grp.security.signOutAll")}
          </Button>
        </Card>
        {canGroup("group.security") && settings ? (
          <Card>
            <h3 className="font-display text-xl">{t("grp.security.adminMfa")}</h3>
            <p className="mt-1 text-sm text-[var(--muted)]">{t("grp.security.adminMfaHint")}</p>
            <label className="mt-3 flex items-center gap-3 font-semibold text-[var(--ink)]">
              <input
                type="checkbox"
                checked={settings.require_admin_mfa}
                onChange={(e) => void toggleMfa(e.target.checked)}
              />
              {t("grp.security.requireAdminMfa")}
            </label>
          </Card>
        ) : null}
        {canGroup("group.security") ? <MfaReadinessCard /> : null}
        {canGroup("group.audit") || canGroup("group.security") ? <AuditIntegrityCard /> : null}
      </div>
      <OwnerMfaCard />
    </div>
  );
}
