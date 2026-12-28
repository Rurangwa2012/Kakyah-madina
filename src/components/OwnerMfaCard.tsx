"use client";

import { FormEvent, useEffect, useState } from "react";
import { Button, Card } from "@/components/ui";
import { getSupabase } from "@/lib/supabase";
import { useI18n } from "@/i18n/I18nProvider";

/**
 * Lets the signed-in owner enrol an authenticator app (TOTP) with Supabase Auth.
 * Making MFA mandatory is a separate setting that the database only accepts
 * from a session that has already passed MFA (lock-out protection).
 */
export function OwnerMfaCard() {
  const { t } = useI18n();
  const [verified, setVerified] = useState<boolean | null>(null);
  const [factorCount, setFactorCount] = useState(0);
  const [factorId, setFactorId] = useState("");
  const [qr, setQr] = useState("");
  const [code, setCode] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function refresh() {
    const { data, error: listError } = await getSupabase().auth.mfa.listFactors();
    if (listError) {
      setError(t("mfa.notAvailable"));
      setVerified(false);
      return;
    }
    const count = (data?.totp ?? []).length;
    setFactorCount(count);
    setVerified(count > 0);
  }

  useEffect(() => {
    void refresh();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function startEnroll() {
    setError("");
    setBusy(true);
    try {
      const supabase = getSupabase();
      const { data: existing } = await supabase.auth.mfa.listFactors();
      for (const factor of existing?.all ?? []) {
        if (factor.status !== "verified") await supabase.auth.mfa.unenroll({ factorId: factor.id });
      }
      const { data, error: enrollError } = await supabase.auth.mfa.enroll({
        factorType: "totp",
        friendlyName: `Kak Yah ${factorCount > 0 ? "backup" : "owner"} ${new Date().toISOString()}`,
      });
      if (enrollError || !data) throw enrollError ?? new Error("enroll failed");
      setFactorId(data.id);
      setQr(data.totp.qr_code);
    } catch {
      setError(t("mfa.notAvailable"));
    } finally {
      setBusy(false);
    }
  }

  async function confirm(event: FormEvent) {
    event.preventDefault();
    setError("");
    setBusy(true);
    try {
      const { error: verifyError } = await getSupabase().auth.mfa.challengeAndVerify({ factorId, code: code.trim() });
      if (verifyError) throw verifyError;
      setQr("");
      setCode("");
      await refresh();
    } catch {
      setError(t("mfa.badCode"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card className="mt-4">
      <h2 className="font-display text-xl">{t("mfa.title")}</h2>
      {verified ? <p className="mt-2 text-sm">{t("mfa.active")}</p> : null}
      {verified ? (
        <p className="mt-1 text-sm" data-testid="mfa-factor-count">{t("rel.mfa.factors", { count: factorCount })}</p>
      ) : null}
      {verified && factorCount < 2 && !qr ? (
        <div className="mt-3">
          <p className="text-sm text-[var(--muted)]">{t("rel.mfa.backupHint")}</p>
          <Button variant="ghost" className="mt-2" disabled={busy} onClick={() => void startEnroll()}>
            {t("rel.mfa.addBackup")}
          </Button>
        </div>
      ) : null}
      {verified === false && !qr ? (
        <Button className="mt-3" disabled={busy} onClick={() => void startEnroll()}>
          {t("mfa.enroll")}
        </Button>
      ) : null}
      {qr ? (
        <form onSubmit={confirm} className="mt-3 grid max-w-sm gap-3">
          <p className="text-sm">{t("mfa.scan")}</p>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={qr} alt="" className="h-48 w-48 rounded-xl bg-white p-2" />
          <label htmlFor="mfa-enroll-code">{t("mfa.code")}</label>
          <input
            id="mfa-enroll-code"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]{6}"
            maxLength={6}
            value={code}
            onChange={(e) => setCode(e.target.value.replace(/\D/g, ""))}
            required
          />
          <Button type="submit" disabled={busy || code.length !== 6}>
            {t("mfa.verify")}
          </Button>
        </form>
      ) : null}
      {error ? <p className="mt-3 text-sm text-red-700">{error}</p> : null}
    </Card>
  );
}
