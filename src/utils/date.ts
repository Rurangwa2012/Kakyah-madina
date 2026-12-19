/**
 * Business dates follow Asia/Riyadh (UTC+3 all year; Saudi Arabia has no daylight saving),
 * whatever time zone the device is set to. The database uses the same rule
 * (public.business_date_key), so a sale at 01:00 in Madinah belongs to that Madinah day.
 */
export const BUSINESS_TIME_ZONE = "Asia/Riyadh";
const OFFSET_MS = 3 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;

function shifted(date: Date): Date {
  return new Date(date.getTime() + OFFSET_MS);
}

function pad(value: number): string {
  return String(value).padStart(2, "0");
}

/** Riyadh calendar date of an instant, as YYYY-MM-DD. */
export function toDateKey(date = new Date()): string {
  const d = shifted(date);
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
}

/** First millisecond of a Riyadh date given as YYYY-MM-DD. */
export function dateKeyStartMs(key: string): number {
  const [y, m, d] = key.split("-").map(Number);
  return Date.UTC(y, m - 1, d) - OFFSET_MS;
}

/** Shifts a YYYY-MM-DD date by whole days. */
export function addDays(key: string, days: number): string {
  return toDateKey(new Date(dateKeyStartMs(key) + days * DAY_MS));
}

/** Reads a datetime-local value ("YYYY-MM-DDTHH:mm") as Riyadh time. */
export function riyadhLocalToMs(value: string): number {
  const [datePart, timePart = "00:00"] = value.split("T");
  const [hh, mm] = timePart.split(":").map(Number);
  return dateKeyStartMs(datePart) + (hh * 60 + mm) * 60 * 1000;
}

export function startOfDay(date = new Date()): Date {
  return new Date(dateKeyStartMs(toDateKey(date)));
}

export function endOfDay(date = new Date()): Date {
  return new Date(startOfDay(date).getTime() + DAY_MS - 1);
}

/** Monday of the Riyadh week. */
export function startOfWeek(date = new Date()): Date {
  const key = toDateKey(date);
  const day = shifted(date).getUTCDay();
  const diff = day === 0 ? 6 : day - 1;
  return new Date(dateKeyStartMs(addDays(key, -diff)));
}

export function startOfMonth(date = new Date()): Date {
  return new Date(dateKeyStartMs(`${toDateKey(date).slice(0, 8)}01`));
}

// Screen dates follow the chosen language (Gregorian calendar, Latin digits). Receipts keep en-GB.
const DISPLAY_LOCALES: Record<string, string> = {
  en: "en-GB",
  ar: "ar-u-ca-gregory-nu-latn",
  ms: "ms-MY",
};
let displayLocale = "en-GB";

export function setDisplayLocale(language: string): void {
  displayLocale = DISPLAY_LOCALES[language] ?? "en-GB";
}

export function formatDateTime(ms: number): string {
  return new Intl.DateTimeFormat(displayLocale, {
    dateStyle: "medium",
    timeStyle: "short",
    timeZone: BUSINESS_TIME_ZONE,
  }).format(new Date(ms));
}

export function formatTime(ms: number): string {
  return new Intl.DateTimeFormat("en-GB", {
    hour: "numeric",
    minute: "2-digit",
    timeZone: BUSINESS_TIME_ZONE,
  }).format(new Date(ms));
}

export function formatDate(ms: number): string {
  return new Intl.DateTimeFormat("en-GB", {
    dateStyle: "medium",
    timeZone: BUSINESS_TIME_ZONE,
  }).format(new Date(ms));
}

export type DateFilter = "today" | "yesterday" | "week" | "month" | "custom";

export function rangeForFilter(
  filter: DateFilter,
  customStart?: string,
  customEnd?: string,
): { start: number; end: number } {
  const now = new Date();
  if (filter === "today") {
    return { start: startOfDay(now).getTime(), end: endOfDay(now).getTime() };
  }
  if (filter === "yesterday") {
    const y = new Date(startOfDay(now).getTime() - DAY_MS);
    return { start: startOfDay(y).getTime(), end: endOfDay(y).getTime() };
  }
  if (filter === "week") {
    return { start: startOfWeek(now).getTime(), end: endOfDay(now).getTime() };
  }
  if (filter === "month") {
    return { start: startOfMonth(now).getTime(), end: endOfDay(now).getTime() };
  }
  const start = customStart ? dateKeyStartMs(customStart) : startOfDay(now).getTime();
  const end = customEnd ? dateKeyStartMs(customEnd) + DAY_MS - 1 : endOfDay(now).getTime();
  return { start, end };
}
