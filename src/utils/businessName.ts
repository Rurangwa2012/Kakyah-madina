import type { Locale } from "@/i18n/messages";

export interface NamedBusiness {
  name: string;
  name_ar?: string | null;
  name_ms?: string | null;
}

/** The business name in the reader's language when the owner configured one; otherwise the registered name. */
export function businessName(business: NamedBusiness | undefined | null, locale: Locale): string {
  if (!business) return "";
  const translated = locale === "ar" ? business.name_ar : locale === "ms" ? business.name_ms : null;
  return translated?.trim() || business.name;
}
