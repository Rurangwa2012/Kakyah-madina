"use client";

import { useI18n } from "@/i18n/I18nProvider";
import { cn } from "@/utils/format";

export function StatusBadge({ active }: { active: boolean }) {
  const { t } = useI18n();
  return (
    <span
      className={cn(
        "inline-flex rounded-full px-2.5 py-0.5 text-xs font-bold",
        active ? "bg-emerald-100 text-emerald-800" : "bg-stone-200 text-stone-700",
      )}
    >
      {active ? t("grp.common.active") : t("grp.common.inactive")}
    </span>
  );
}

export function FormError({ message }: { message: string }) {
  if (!message) return null;
  return (
    <p role="alert" className="rounded-xl bg-red-50 p-3 text-sm text-red-800">
      {message}
    </p>
  );
}

export function FormNotice({ message }: { message: string }) {
  if (!message) return null;
  return (
    <p role="status" className="rounded-xl bg-emerald-50 p-3 text-sm text-emerald-800">
      {message}
    </p>
  );
}

export function errorText(err: unknown): string {
  return err instanceof Error ? err.message : String((err as { message?: string })?.message ?? err);
}
