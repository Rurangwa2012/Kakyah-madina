"use client";

import { FormEvent, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/hooks/useAuth";
import { Button } from "@/components/ui";
import { useI18n } from "@/i18n/I18nProvider";
import { authErrorKey } from "@/lib/userProfile";

export default function LoginPage() {
  const { login, configured, loading, profile, firebaseUser, needsMfa, verifyMfa, logout } = useAuth();
  const { t } = useI18n();
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [code, setCode] = useState("");

  useEffect(() => {
    if (loading || needsMfa) return;
    if (firebaseUser && profile?.active) {
      router.replace(profile.role === "owner" ? "/dashboard" : "/pos");
      return;
    }
    if (firebaseUser && !profile?.active) {
      router.replace("/unauthorized");
    }
  }, [loading, firebaseUser, profile, router, needsMfa]);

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

  if (!loading && firebaseUser && needsMfa) {
    return (
      <div className="flex min-h-screen items-center justify-center p-4">
        <form
          onSubmit={onVerify}
          className="w-full max-w-md rounded-3xl border border-[var(--line)] bg-[var(--panel)] p-8 shadow-lg"
        >
          <h1 className="font-display text-center text-3xl">{t("mfa.title")}</h1>
          <p className="mb-6 mt-2 text-center text-[var(--muted)]">{t("mfa.codeHint")}</p>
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
          {error ? <p className="mt-3 text-sm text-red-700">{error}</p> : null}
          <Button type="submit" disabled={busy || code.length !== 6} className="mt-6 w-full">
            {t("mfa.verify")}
          </Button>
          <Button type="button" variant="ghost" className="mt-2 w-full" onClick={() => void logout()}>
            {t("logout")}
          </Button>
        </form>
      </div>
    );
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

  return (
    <div className="flex min-h-screen items-center justify-center p-4">
      <form
        onSubmit={onSubmit}
        className="w-full max-w-md rounded-3xl border border-[var(--line)] bg-[var(--panel)] p-8 shadow-lg"
      >
        <p className="text-center text-xs tracking-[0.3em] text-[var(--gold)]">{t("brandFood")}</p>
        <h1 className="font-display mt-2 text-center text-4xl">KAK YAH</h1>
        <p className="mb-8 text-center text-lg text-[var(--muted)]">{t("brandSub")}</p>
        <label htmlFor="email">{t("email")}</label>
        <input
          id="email"
          type="email"
          autoComplete="username"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          required
        />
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
        {error ? <p className="mt-3 text-sm text-red-700">{error}</p> : null}
        {!loading && !configured ? (
          <p className="mt-3 text-sm text-red-700">{t("loginFirebaseMissing")}</p>
        ) : null}
        <Button type="submit" disabled={busy || loading || !configured} className="mt-6 w-full">
          {busy ? t("signingIn") : t("login")}
        </Button>
      </form>
    </div>
  );
}
