"use client";

import { FormEvent, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { AuthLayout } from "@/components/AuthLayout";
import { Button } from "@/components/ui";
import { useI18n } from "@/i18n/I18nProvider";
import { authErrorKey } from "@/lib/userProfile";
import { getSupabase } from "@/lib/supabase";
import { landingPath } from "@/services/access";

type Mode = "login" | "forgot";

export default function LoginPage() {
  const { login, configured, loading, profile, firebaseUser, needsMfa, verifyMfa, logout } = useAuth();
  const { access, loading: accessLoading } = useAccess();
  const { t } = useI18n();
  const router = useRouter();
  const [mode, setMode] = useState<Mode>("login");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState(false);
  const [code, setCode] = useState("");

  useEffect(() => {
    if (loading || accessLoading || needsMfa || !firebaseUser) return;
    router.replace(profile?.active ? landingPath(access) : "/unauthorized");
  }, [loading, accessLoading, firebaseUser, profile, access, router, needsMfa]);

  async function onVerify(event: FormEvent) {
    event.preventDefault();
    setError("");
    setBusy(true);
    try {
      await verifyMfa(code);
      setCode("");
    } catch {
      setError(t("mfa.badCode"));
    } finally {
      setBusy(false);
    }
  }

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    setError("");
    setBusy(true);
    try {
      await login(email.trim(), password);
    } catch (err) {
      setError(t(authErrorKey(err)));
    } finally {
      setBusy(false);
    }
  }

  async function onForgot(event: FormEvent) {
    event.preventDefault();
    setError("");
    setNotice("");
    setBusy(true);
    try {
      // Same answer whether or not the address exists, so accounts cannot be discovered.
      await getSupabase().auth.resetPasswordForEmail(email.trim(), {
        redirectTo: `${window.location.origin}/reset-password`,
      });
      setNotice(t("grp.login.resetSent"));
    } catch {
      setNotice(t("grp.login.resetSent"));
    } finally {
      setBusy(false);
    }
  }

  if (!loading && firebaseUser && needsMfa) {
    return (
      <AuthLayout>
        <form onSubmit={onVerify} className="rounded-3xl border border-[var(--line)] bg-[var(--panel)] p-8 shadow-sm">
          <h2 className="font-display text-3xl">{t("mfa.title")}</h2>
          <p className="mb-6 mt-2 text-[var(--muted)]">{t("mfa.codeHint")}</p>
          <label htmlFor="mfa-code">{t("mfa.code")}</label>
          <input
            id="mfa-code"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]{6}"
            maxLength={6}
            value={code}
            onChange={(e) => setCode(e.target.value.replace(/\D/g, ""))}
            required
          />
          {error ? <p role="alert" className="mt-3 text-sm text-red-700">{error}</p> : null}
          <Button type="submit" disabled={busy || code.length !== 6} className="mt-6 w-full">
            {t("mfa.verify")}
          </Button>
          <Button type="button" variant="ghost" className="mt-2 w-full" onClick={() => void logout()}>
            {t("logout")}
          </Button>
        </form>
      </AuthLayout>
    );
  }

  return (
    <AuthLayout>
      <div className="rounded-3xl border border-[var(--line)] bg-[var(--panel)] p-8 shadow-sm">
        <h2 className="font-display text-3xl">{mode === "login" ? t("grp.login.title") : t("grp.login.forgotTitle")}</h2>
        <p className="mb-6 mt-1 text-[var(--muted)]">
          {mode === "login" ? t("grp.login.subtitle") : t("grp.login.forgotHint")}
        </p>
        <form onSubmit={mode === "login" ? onSubmit : onForgot}>
          <label htmlFor="email">{t("email")}</label>
          <input
            id="email"
            type="email"
            autoComplete="username"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            required
          />
          {mode === "login" ? (
            <>
              <div className="h-4" />
              <label htmlFor="password">{t("password")}</label>
              <input
                id="password"
                type="password"
                autoComplete="current-password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
              />
            </>
          ) : null}
          {error ? <p role="alert" className="mt-3 text-sm text-red-700">{error}</p> : null}
          {notice ? <p role="status" className="mt-3 rounded-xl bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p> : null}
          {!loading && !configured ? <p className="mt-3 text-sm text-red-700">{t("loginFirebaseMissing")}</p> : null}
          <Button type="submit" disabled={busy || loading || !configured} className="mt-6 w-full">
            {mode === "login" ? (busy ? t("signingIn") : t("login")) : t("grp.login.sendReset")}
          </Button>
        </form>
        <button
          type="button"
          onClick={() => {
            setMode(mode === "login" ? "forgot" : "login");
            setError("");
            setNotice("");
          }}
          className="mt-4 w-full text-center text-sm font-semibold text-[var(--spice)] hover:underline"
        >
          {mode === "login" ? t("grp.login.forgot") : t("grp.login.back")}
        </button>
      </div>
      <p className="mt-6 text-center text-xs text-[var(--muted)]">{t("grp.login.accountsNote")}</p>
    </AuthLayout>
  );
}
