"use client";

import { useEffect, useState } from "react";
import { useAuth } from "@/hooks/useAuth";
import { useI18n } from "@/i18n/I18nProvider";
import { getSupabase } from "@/lib/supabase";
import { buildEnvironment, environmentBanner, type AppEnvironment } from "@/lib/environment";

const STYLE = {
  local: "bg-sky-700 text-white",
  staging: "bg-amber-400 text-[var(--ink)]",
  mismatch: "bg-red-700 text-white",
} as const;

/** Always-visible strip on non-production deployments so test data is never mistaken for live data. */
export function EnvironmentBanner() {
  const { firebaseUser } = useAuth();
  const { t } = useI18n();
  const [database, setDatabase] = useState<AppEnvironment | null>(null);

  useEffect(() => {
    if (!firebaseUser) return;
    let alive = true;
    void getSupabase()
      .rpc("app_environment")
      .then(({ data }) => {
        if (alive && (data === "local" || data === "staging" || data === "production")) setDatabase(data);
      });
    return () => {
      alive = false;
    };
  }, [firebaseUser]);

  const state = environmentBanner(buildEnvironment(), database);
  if (!state) return null;
  return (
    <div role="status" data-testid="environment-banner" data-environment={state}
      className={`sticky top-0 z-50 px-4 py-1.5 text-center text-sm font-bold ${STYLE[state]}`}>
      {t(`grp.env.${state}`)}
    </div>
  );
}
