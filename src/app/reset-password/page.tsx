"use client";

import { FormEvent, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { AuthLayout } from "@/components/AuthLayout";
import { Button } from "@/components/ui";
import { useAuth } from "@/hooks/useAuth";
import { useI18n } from "@/i18n/I18nProvider";
import { getSupabase } from "@/lib/supabase";

const MIN_LENGTH = 10;

/** Opened from the password-reset email. Supabase signs the person in for this one purpose. */
export default function ResetPasswordPage() {
  const { firebaseUser, loading, logout } = useAuth();
  const { t } = useI18n();
  const router = useRouter();
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);
  const [waited, setWaited] = useState(false);

  useEffect(() => {
    const timer = window.setTimeout(() => setWaited(true), 2500);
    return () => window.clearTimeout(timer);
  }, []);

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    setError("");
    if (password.length < MIN_LENGTH) {
      setError(t("grp.reset.tooShort"));
      return;
    }
    if (password !== confirm) {
      setError(t("grp.reset.mismatch"));
      return;
    }
    setBusy(true);
    const { error: updateError } = await getSupabase().auth.updateUser({ password });
    setBusy(false);
    if (updateError) {
      setError(t("grp.reset.failed"));
      return;
    }
    setDone(true);
    // sign out everywhere so the new password is needed from now on
    await getSupabase().auth.signOut({ scope: "global" });
    await logout().catch(() => undefined);
  }

  const linkValid = Boolean(firebaseUser);

  return (
    <AuthLayout>
      <div className="rounded-3xl border border-[var(--line)] bg-[var(--panel)] p-8 shadow-sm">
        <h2 className="font-display text-3xl">{t("grp.reset.title")}</h2>
        {done ? (
          <>
            <p role="status" className="mt-4 rounded-xl bg-emerald-50 p-3 text-sm text-emerald-800">{t("grp.reset.done")}</p>
            <Button className="mt-6 w-full" onClick={() => router.replace("/login")}>
              {t("login")}
            </Button>
          </>
        ) : !linkValid ? (
          <p className="mt-4 text-[var(--muted)]">{loading || !waited ? t("loadingSession") : t("grp.reset.invalid")}</p>
        ) : (
          <form onSubmit={onSubmit} className="mt-4">
            <label htmlFor="new-password">{t("grp.reset.newPassword")}</label>
            <input
              id="new-password"
              type="password"
              autoComplete="new-password"
              minLength={MIN_LENGTH}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              required
            />
            <div className="h-4" />
            <label htmlFor="confirm-password">{t("grp.reset.confirm")}</label>
            <input
              id="confirm-password"
              type="password"
              autoComplete="new-password"
              value={confirm}
              onChange={(e) => setConfirm(e.target.value)}
              required
            />
            {error ? <p role="alert" className="mt-3 text-sm text-red-700">{error}</p> : null}
            <Button type="submit" disabled={busy} className="mt-6 w-full">
              {t("grp.reset.save")}
            </Button>
          </form>
        )}
      </div>
    </AuthLayout>
  );
}
