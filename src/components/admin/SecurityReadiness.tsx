"use client";

import { useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { FormError, errorText } from "@/components/admin/StatusBadge";
import { useI18n } from "@/i18n/I18nProvider";
import { getMfaReadiness, verifyAuditChain, type AuditChainResult, type MfaReadiness } from "@/services/security";

/** Who holds sensitive powers without a second factor (needs group.security). */
export function MfaReadinessCard() {
  const { t } = useI18n();
  const [report, setReport] = useState<MfaReadiness | null>(null);
  const [error, setError] = useState("");

  useEffect(() => {
    getMfaReadiness().then(setReport).catch((err: unknown) => setError(errorText(err)));
  }, []);

  return (
    <Card data-testid="mfa-readiness">
      <h3 className="font-display text-xl">{t("rel.mfa.readiness")}</h3>
      <p className="mt-1 text-sm text-[var(--muted)]">{t("rel.mfa.readinessHint")}</p>
      <FormError message={error} />
      {report ? (
        <div className="mt-3 overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="text-start text-xs uppercase text-[var(--muted)]">
                <th className="py-1 text-start">{t("rel.mfa.person")}</th>
                <th className="py-1 text-start">{t("rel.mfa.scope")}</th>
                <th className="py-1 text-end">{t("rel.mfa.powers")}</th>
                <th className="py-1 text-end">{t("rel.mfa.devices")}</th>
              </tr>
            </thead>
            <tbody>
              {report.people.map((person) => (
                <tr key={person.user_id} className="border-t border-[var(--line)]">
                  <td className="py-1.5">{person.name}</td>
                  <td className="py-1.5">{person.group_wide ? t("rel.mfa.groupWide") : t("rel.mfa.business")}</td>
                  <td className="py-1.5 text-end">{person.sensitive_permissions}</td>
                  <td className={`py-1.5 text-end font-semibold ${person.verified_factors > 0 ? "text-emerald-700" : "text-amber-800"}`}>
                    {person.verified_factors > 0 ? `${t("rel.mfa.ready")} (${person.verified_factors})` : t("rel.mfa.missing")}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : null}
    </Card>
  );
}

/** Recalculates the audit-log hash chain (needs group.audit or group.security). */
export function AuditIntegrityCard() {
  const { t } = useI18n();
  const [result, setResult] = useState<AuditChainResult | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function verify() {
    setBusy(true);
    setError("");
    try {
      setResult(await verifyAuditChain());
    } catch (err) {
      setError(errorText(err));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card data-testid="audit-integrity">
      <h3 className="font-display text-xl">{t("rel.audit.title")}</h3>
      <p className="mt-1 text-sm text-[var(--muted)]">{t("rel.audit.hint")}</p>
      <Button variant="ghost" className="mt-3" disabled={busy} onClick={() => void verify()}>
        {t("rel.audit.verify")}
      </Button>
      <FormError message={error} />
      {result ? (
        <p data-testid="audit-result" data-ok={String(result.ok)}
          className={`mt-3 text-sm font-semibold ${result.ok ? "text-emerald-700" : "text-amber-800"}`}>
          {result.ok
            ? t("rel.audit.ok", { chained: result.chained_rows, legacy: result.legacy_rows })
            : result.first_broken_seq !== null
              ? t("rel.audit.broken", { seq: result.first_broken_seq })
              : t("rel.audit.legacyBroken")}
        </p>
      ) : null}
    </Card>
  );
}
