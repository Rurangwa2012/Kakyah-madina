"use client";

import { useI18n } from "@/i18n/I18nProvider";
import type { PaymentMethod } from "@/types";
import { cn } from "@/utils/format";

/**
 * One clearly selected payment method. Cash stands alone; each electronic method
 * (Mada, Visa, other cards, Apple Pay) is its own option so the right one is recorded.
 */
export function PaymentMethodPicker({
  methods,
  value,
  onChange,
}: {
  methods: PaymentMethod[];
  value: PaymentMethod;
  onChange: (method: PaymentMethod) => void;
}) {
  const { t } = useI18n();
  const cash = methods.filter((m) => m === "cash");
  const electronic = methods.filter((m) => m !== "cash");

  const option = (method: PaymentMethod) => {
    const selected = value === method;
    return (
      <button
        key={method}
        type="button"
        role="radio"
        aria-checked={selected}
        data-method={method}
        onClick={() => onChange(method)}
        className={cn(
          "flex min-h-12 items-center justify-between gap-2 rounded-xl border-2 px-3 text-start text-base font-bold transition",
          selected
            ? "border-[var(--leaf)] bg-[var(--leaf)] text-white shadow-sm"
            : "border-[var(--line)] bg-white text-[var(--ink)] hover:border-[var(--leaf)]",
        )}
      >
        <span>{t(method)}</span>
        <span
          aria-hidden
          className={cn(
            "flex h-5 w-5 shrink-0 items-center justify-center rounded-full border-2 text-xs",
            selected ? "border-white bg-white text-[var(--leaf)]" : "border-[var(--line)]",
          )}
        >
          {selected ? "✓" : ""}
        </span>
      </button>
    );
  };

  return (
    <div role="radiogroup" aria-label={t("grp.pos.paymentMethod")} className="mt-4 space-y-2" data-testid="payment-methods">
      <p className="text-xs font-bold uppercase tracking-wider text-[var(--muted)]">{t("grp.pos.paymentMethod")}</p>
      {cash.length > 0 ? <div className="grid">{cash.map(option)}</div> : null}
      {electronic.length > 0 ? (
        <>
          <p className="pt-1 text-xs font-semibold text-[var(--muted)]">{t("grp.pos.electronic")}</p>
          <div className="grid grid-cols-2 gap-2">{electronic.map(option)}</div>
        </>
      ) : null}
    </div>
  );
}
