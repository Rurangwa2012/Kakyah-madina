"use client";

import { LanguageSwitcher } from "@/components/LanguageSwitcher";
import { useI18n } from "@/i18n/I18nProvider";

/** Two-panel layout for sign-in screens: group brand on one side, the form on the other. */
export function AuthLayout({ children }: { children: React.ReactNode }) {
  const { t } = useI18n();
  return (
    <div className="grid min-h-screen lg:grid-cols-[1.1fr_1fr]">
      <section className="relative hidden overflow-hidden bg-[var(--ink)] p-12 text-[var(--panel)] lg:flex lg:flex-col lg:justify-between">
        <div>
          <p className="text-xs font-semibold tracking-[0.35em] text-[var(--gold)]">KAK YAH GROUP</p>
          <h1 className="font-display mt-4 max-w-md text-5xl leading-tight text-white">{t("grp.login.headline")}</h1>
          <p className="mt-4 max-w-md text-lg text-[#e4d3bd]">{t("grp.login.tagline")}</p>
        </div>
        <ul className="grid max-w-md gap-3">
          {(["restaurant", "catering", "laundry", "finance"] as const).map((w) => (
            <li key={w} className="flex items-center gap-3 rounded-2xl bg-white/5 px-4 py-3">
              <span className="h-2.5 w-2.5 rounded-full bg-[var(--gold)]" />
              <span className="font-semibold text-white">{t(`grp.workspace.${w}`)}</span>
            </li>
          ))}
        </ul>
        <p className="text-xs text-[#cdb8a0]">{t("grp.login.footer")}</p>
        <div aria-hidden className="pointer-events-none absolute -end-24 -top-24 h-80 w-80 rounded-full border-[40px] border-[var(--spice)]/30" />
      </section>
      <section className="flex flex-col">
        <div className="flex items-center justify-between p-4 sm:p-6">
          <p className="text-xs font-semibold tracking-[0.3em] text-[var(--gold)] lg:invisible">KAK YAH GROUP</p>
          <LanguageSwitcher />
        </div>
        <div className="flex flex-1 items-center justify-center px-4 pb-12 sm:px-8">
          <div className="w-full max-w-md">{children}</div>
        </div>
      </section>
    </div>
  );
}
